import Foundation

enum SteamError: LocalizedError {
    case notConnected
    case connection(String)
    case timeout
    case logon(EResult)
    case auth(EResult)
    case service(method: String, result: EResult)
    case transport(String)
    case cancelled
    case denied(String)

    /// Transport-level failures where a reconnect + retry is safe.
    var isRecoverable: Bool {
        switch self {
        case .notConnected, .transport: return true
        default: return false
        }
    }

    var errorDescription: String? {
        switch self {
        case .notConnected: return "尚未连接 Steam。"
        case .connection: return "无法连接 Steam，请检查网络后重试。"
        case .timeout: return "Steam 请求超时，请检查网络后重试。"
        case .logon(let result): return "Steam 登录失败：\(result.display)"
        case .auth(let result): return "Steam 验证失败：\(result.display)"
        case .service(_, let result): return "Steam 请求失败：\(result.display)"
        case .transport(let message): return message
        case .cancelled: return "操作已取消。"
        case .denied(let message): return message
        }
    }
}

enum SteamStatus: Equatable {
    case offline
    case connecting
    case anonymous
    case loggedIn(name: String)

    var title: String {
        switch self {
        case .offline: return "离线"
        case .connecting: return "连接中…"
        case .anonymous: return "公开浏览"
        case .loggedIn(let name): return name.isEmpty ? "已登录" : name
        }
    }

    var isAuthenticated: Bool {
        if case .loggedIn = self { return true }
        return false
    }
}

struct LoginChallenge {
    var confirmations: [SteamAuthMessages.Confirmation]
    var primary: SteamAuthMessages.Confirmation?
    var steamID: UInt64

    var needsDeviceConfirmation: Bool { primary?.type == .deviceConfirmation }
    var needsCode: Bool { primary?.type == .deviceCode || primary?.type == .emailCode }
}

/// One CM connection: websocket transport, envelope framing, `CMsgMulti`
/// expansion, job correlation, logon and unified-message calls.
///
/// The wire behaviour here was validated against live Steam servers with the
/// Python reference client in `port/tools/steam_client_ref.py`.
actor SteamSession {
    private let urlSession: URLSession
    private var socket: URLSessionWebSocketTask?
    private var receiver: Task<Void, Never>?
    private var heartbeat: Task<Void, Never>?

    private var pending: [UInt64: CheckedContinuation<SteamPacket, Error>] = [:]
    private var logonWaiter: CheckedContinuation<SteamPacket, Error>?
    private var nextJob: UInt64 = 0x5745_0000_0000_0000
    private var lastPacketAt = Date()
    private var lastHost: String?
    private var closed = false

    private(set) var steamID: UInt64 = 0
    private(set) var cellID: UInt32 = 0
    private(set) var heartbeatSeconds: Int32 = 9
    private(set) var status: SteamStatus = .offline

    /// Bumped every time a socket is opened. A receiver only reacts to a
    /// failure if it still belongs to the current connection, otherwise a
    /// late error from a replaced socket would null the new one.
    private var connectionGeneration = 0

    /// True while a password/guard-code flow is waiting for Steam.
    var isAuthenticating: Bool { pendingAuth != nil }

    /// Invoked when the transport drops, so the UI can stop claiming "已登录".
    private var transportLostHandler: (@Sendable () -> Void)?

    func setTransportLostHandler(_ handler: (@Sendable () -> Void)?) {
        transportLostHandler = handler
    }

    /// True only while a live socket exists. `status` alone is not enough: it is
    /// set to `.loggedIn` by the logon reply and then never updated when the
    /// connection silently dies.
    var isConnected: Bool { socket != nil }

    private var pendingAuth: PendingAuth?

    private struct PendingAuth {
        var clientID: UInt64
        var requestID: Data
        var steamID: UInt64
        var confirmations: [SteamAuthMessages.Confirmation]
        var interval: Double
    }

    private static let bootstrapHosts = [
        "cmp1-hkg1.steamserver.net",
        "cmp1-sgp1.steamserver.net",
        "cmp1-sea1.steamserver.net"
    ]

    init() {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 30
        configuration.waitsForConnectivity = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        urlSession = URLSession(configuration: configuration)
    }

    // MARK: Lifecycle

    func isLoggedOn() -> Bool { steamID != 0 && socket != nil }

    func reset() async {
        closed = true
        receiver?.cancel()
        heartbeat?.cancel()
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        for (_, continuation) in pending {
            continuation.resume(throwing: SteamError.cancelled)
        }
        pending.removeAll()
        if let waiter = logonWaiter {
            waiter.resume(throwing: SteamError.cancelled)
            logonWaiter = nil
        }
        steamID = 0
        status = .offline
        closed = false
    }

    func disconnect() async {
        // A password login owns the connection; a background refresh must
        // not kill it (that produced "尚未连接 Steam" on the guard-code sheet).
        guard pendingAuth == nil else {
            Log.warn("Steam", "登录进行中，忽略断线请求")
            return
        }
        await reset()
    }

    /// Tears the socket down without touching `pendingAuth`, then lets the
    /// next `call` reconnect. Used to retry a request after suspension.
    private func hardReconnect() async {
        connectionGeneration &+= 1
        receiver?.cancel()
        receiver = nil
        heartbeat?.cancel()
        heartbeat = nil
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        for (_, continuation) in pending {
            continuation.resume(throwing: SteamError.transport("正在重连，请重试。"))
        }
        pending.removeAll()
        if let waiter = logonWaiter {
            waiter.resume(throwing: SteamError.transport("正在重连，请重试。"))
            logonWaiter = nil
        }
        status = .offline
    }

    private func hosts() -> [String] {
        var result: [String] = []
        if let lastHost { result.append(lastHost) }
        for host in Self.bootstrapHosts where !result.contains(host) {
            result.append(host)
        }
        return result
    }

    private func openSocket() async throws {
        if socket != nil { return }
        status = .connecting
        Log.info("Steam", "开始建立 WebSocket 连接")
        var lastError: Error = SteamError.connection("")
        for host in hosts() {
            do {
                try await openSocket(host: host)
                Log.info("Steam", "已连接 \(host)")
                lastHost = host
                UserDefaults.standard.set(host, forKey: "steam.lastHost")
                return
            } catch {
                lastError = error
                Log.warn("Steam", "连接失败 \(host)：\(error.localizedDescription)")
                socket?.cancel(with: .goingAway, reason: nil)
                socket = nil
                receiver?.cancel()
                receiver = nil
            }
        }
        status = .offline
        throw SteamError.connection((lastError as? LocalizedError)?.errorDescription ?? "无法连接 Steam")
    }

    private func openSocket(host: String) async throws {
        guard let url = URL(string: "wss://\(host):443/cmsocket/") else {
            throw SteamError.connection("Steam 节点地址无效")
        }
        let task = urlSession.webSocketTask(with: url)
        task.resume()
        socket = task
        closed = false
        connectionGeneration &+= 1
        let generation = connectionGeneration
        lastPacketAt = Date()
        startReceiver(generation: generation)
        try await send(EMSG: .clientHello, header: SteamHeader(steamID: 0), body: SteamLogon.hello())
        startHeartbeat(generation: generation)
    }

    private func startReceiver(generation: Int) {
        receiver?.cancel()
        receiver = Task { [weak self] in
            guard let self else { return }
            while true {
                let finished = await self.isClosed
                if finished { return }
                guard let socket = await self.currentSocket else { return }
                do {
                    let message = try await socket.receive()
                    switch message {
                    case .data(let data):
                        await self.handle(data)
                    case .string:
                        break
                    @unknown default:
                        break
                    }
                } catch {
                    await self.handleDisconnect(error, generation: generation)
                    return
                }
            }
        }
    }

    private var isClosed: Bool { closed }
    private var currentSocket: URLSessionWebSocketTask? { socket }

    private func handleDisconnect(_ error: Error, generation: Int) async {
        // A stale receiver must not clear the socket that replaced it.
        guard generation == connectionGeneration else { return }
        let hadSocket = socket != nil
        socket = nil
        steamID = 0
        status = .offline
        if let waiter = logonWaiter {
            waiter.resume(throwing: SteamError.transport("Steam 连接中断，请检查网络后重试。"))
            logonWaiter = nil
        }
        for (_, continuation) in pending {
            continuation.resume(throwing: SteamError.transport("Steam 连接中断，请重新连接后重试。"))
        }
        pending.removeAll()
        if hadSocket {
            Log.warn("Steam", "连接中断：\(error.localizedDescription)")
            transportLostHandler?()
        }
    }

    private func startHeartbeat(generation: Int) {
        heartbeat?.cancel()
        heartbeat = Task { [weak self] in
            guard let self else { return }
            while true {
                try? await Task.sleep(nanoseconds: 20 * 1_000_000_000)
                if Task.isCancelled { return }
                let stopped = await self.isClosed
                if stopped { return }
                let idle = await self.idleSeconds
                if idle > 45 {
                    await self.handleDisconnect(SteamError.timeout, generation: generation)
                    return
                }
                try? await self.sendHeartbeat()
            }
        }
    }

    private var idleSeconds: TimeInterval { Date().timeIntervalSince(lastPacketAt) }

    private func sendHeartbeat() async throws {
        guard socket != nil else { return }
        var body = ProtoWriter()
        body.bool(1, true)
        try await send(EMSG: .clientHeartbeat, header: SteamHeader(steamID: steamID), body: body.data)
    }

    // MARK: Framing

    private func send(EMSG msg: EMsg, header: SteamHeader, body: Data) async throws {
        guard let socket else { throw SteamError.notConnected }
        let payload = SteamPacket.encode(msg: msg, header: header, body: body)
        try await socket.send(.data(payload))
    }

    private func handle(_ data: Data) async {
        guard let packet = SteamPacket.decode(data) else { return }
        lastPacketAt = Date()
        if packet.msg == EMsg.multi.rawValue {
            for inner in Self.expandMulti(packet.body) {
                dispatch(inner)
            }
            return
        }
        dispatch(packet)
    }

    /// CMsgMulti: `size_unzipped=1`, `message_body=2` (gzip when size != 0),
    /// payload = repeated `[u32 length][envelope]`.
    static func expandMulti(_ body: Data) -> [SteamPacket] {
        let reader = ProtoReader(body)
        guard let raw = reader.data(2) else { return [] }
        let uncompressed = Int(reader.uint(1) ?? 0)
        var payload = raw
        if uncompressed > 0 {
            guard let inflated = Codecs.gunzip(raw, expectedSize: uncompressed) else { return [] }
            payload = inflated
        }
        let bytes = [UInt8](payload)
        var offset = 0
        var packets: [SteamPacket] = []
        while offset + 4 <= bytes.count {
            let length = Int(bytes[offset]) | Int(bytes[offset + 1]) << 8
                | Int(bytes[offset + 2]) << 16 | Int(bytes[offset + 3]) << 24
            offset += 4
            guard length > 0, offset + length <= bytes.count else { break }
            if let packet = SteamPacket.decode(Data(bytes[offset..<(offset + length)])) {
                packets.append(packet)
            }
            offset += length
        }
        return packets
    }

    private func dispatch(_ packet: SteamPacket) {
        let target = packet.header.jobIDTarget
        if target != UInt64.max, let continuation = pending.removeValue(forKey: target) {
            continuation.resume(returning: packet)
            return
        }
        switch packet.msg {
        case EMsg.clientLogOnResponse.rawValue:
            if let waiter = logonWaiter {
                logonWaiter = nil
                waiter.resume(returning: packet)
            }
        case EMsg.clientLoggedOff.rawValue:
            steamID = 0
            status = .offline
            if let waiter = logonWaiter {
                logonWaiter = nil
                let code = Int32(bitPattern: UInt32(packet.body.first ?? 0))
                waiter.resume(throwing: SteamError.logon(EResult(rawValue: code) ?? .fail))
            }
        default:
            break
        }
    }

    // MARK: Logon

    func connectOnly() async throws {
        try await openSocket()
    }

    func logonAnonymous() async throws {
        try await openSocket()
        let (header, body) = SteamLogon.anonymousLogon(machineID: DeviceIdentity.machineID)
        try await performLogon(header: header, body: body)
        status = .anonymous
    }

    func logon(token: String, accountName: String) async throws {
        try await openSocket()
        let (header, body) = SteamLogon.tokenLogon(
            accountName: accountName,
            accessToken: token,
            loginID: SteamCrypto.randomLoginID(),
            machineID: DeviceIdentity.machineID,
            machineName: DeviceIdentity.machineName,
            cellID: cellID
        )
        try await performLogon(header: header, body: body)
        status = .loggedIn(name: accountName)
    }

    private func performLogon(header: SteamHeader, body: Data) async throws {
        Log.info("Steam", "发送 Logon 请求")
        let reply = try await queueLogon(header: header, body: body)
        let result = SteamLogon.parseLogonResponse(reply.body)
        guard result.result == .ok else {
            Log.error("Steam", "Logon 被拒绝：\(result.result) \(result.result.display)")
            throw SteamError.logon(result.result)
        }
        Log.info("Steam", "Logon 成功 steamID=\(reply.header.steamID) cell=\(result.cellID)")
        steamID = reply.header.steamID != 0 ? reply.header.steamID : result.steamID
        cellID = result.cellID
        heartbeatSeconds = max(9, result.heartbeatSeconds)
    }

    private func queueLogon(header: SteamHeader, body: Data) async throws -> SteamPacket {
        try await withCheckedThrowingContinuation { continuation in
            logonWaiter = continuation
            Task {
                do {
                    try await self.send(EMSG: .clientLogon, header: header, body: body)
                } catch {
                    await self.failLogon(error)
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + 40) { [weak self] in
                    Task { await self?.timeoutLogon() }
                }
            }
        }
    }

    private func failLogon(_ error: Error) {
        if let waiter = logonWaiter {
            logonWaiter = nil
            waiter.resume(throwing: error)
        }
    }

    private func timeoutLogon() {
        if let waiter = logonWaiter {
            logonWaiter = nil
            waiter.resume(throwing: SteamError.timeout)
        }
    }

    // MARK: Unified service calls

    func call(_ method: String, _ request: Data, timeout: TimeInterval = 35) async throws -> Data {
        let started = Date()
        do {
            let data = try await callUnlogged(method, request, timeout: timeout)
            Log.debug("Steam", "\(method) ok \(Int(Date().timeIntervalSince(started) * 1000))ms \(data.count)B")
            return data
        } catch {
            Log.error("Steam", "\(method) 失败：\(error.localizedDescription)")
            // iOS closes the WebSocket while the app is suspended, e.g. when
            // the user switches to Mail to read a guard code. Reconnect and
            // retry once: every unified call we make is a read.
            if let steamError = error as? SteamError, steamError.isRecoverable {
                Log.warn("Steam", "\(method) 连接异常，重连后重试一次")
                await hardReconnect()
                let data = try await callUnlogged(method, request, timeout: timeout)
                Log.info("Steam", "\(method) 重试成功")
                return data
            }
            throw error
        }
    }

    private func callUnlogged(_ method: String, _ request: Data, timeout: TimeInterval) async throws -> Data {
        try await openSocket()
        let job = nextJobID()
        var header = SteamHeader(steamID: steamID)
        header.jobIDSource = job
        header.targetJobName = method
        let msg: EMsg = steamID == 0 ? .serviceCallFromClientNonAuthed : .serviceCallFromClient
        try await send(EMSG: msg, header: header, body: request)
        let reply = try await awaitJob(job, timeout: timeout)
        let result = EResult(rawValue: reply.header.eresult) ?? .fail
        guard result == .ok else {
            if !reply.header.errorMessage.isEmpty {
                throw SteamError.service(method: method, result: result)
            }
            throw SteamError.service(method: method, result: result)
        }
        return reply.body
    }

    private func nextJobID() -> UInt64 {
        nextJob = nextJob &+ 1
        return nextJob
    }

    private func awaitJob(_ job: UInt64, timeout: TimeInterval) async throws -> SteamPacket {
        try await withCheckedThrowingContinuation { continuation in
            pending[job] = continuation
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self] in
                Task { await self?.timeoutJob(job) }
            }
        }
    }

    private func timeoutJob(_ job: UInt64) {
        guard let continuation = pending.removeValue(forKey: job) else { return }
        continuation.resume(throwing: SteamError.timeout)
    }

    // MARK: Workshop

    func query(_ query: WorkshopQuery) async throws -> WorkshopQueryWire.Page {
        try query.validate()
        let body = try await call("PublishedFile.QueryFiles#1", WorkshopQueryWire.build(query))
        return WorkshopQueryWire.parse(body)
    }

    func details(id: UInt64) async throws -> WorkshopItem {
        let body = try await call("PublishedFile.GetDetails#1", WorkshopQueryWire.detailsRequest(id))
        guard let item = WorkshopQueryWire.detailsResponse(body) else {
            throw SteamError.denied("作品不存在、不可访问或不属于 Wallpaper Engine。")
        }
        return item
    }

    func vote(id: UInt64, up: Bool) async throws {
        _ = try await call("PublishedFile.Vote#1", WorkshopQueryWire.voteRequest(id, up: up))
    }

    func myVote(id: UInt64) async throws -> Bool? {
        let body = try await call("PublishedFile.GetUserVoteSummary#1", WorkshopQueryWire.userVoteRequest(id))
        return WorkshopQueryWire.userVoteResponse(body)
    }

    func comments(creator: UInt64, itemID: UInt64, start: Int, count: Int) async throws -> WorkshopComments.Page {
        let body = try await call(WorkshopComments.method,
                                  WorkshopComments.request(creator: creator, itemID: itemID, start: start, count: count))
        return WorkshopComments.parse(body, requestedStart: start)
    }

    // MARK: Content / depot

    func contentServers() async throws -> [ContentServerDirectory.Server] {
        let body = try await call(ContentServerDirectory.getServers,
                                  ContentServerDirectory.serversRequest(cellID: cellID))
        return ContentServerDirectory.parseServers(body)
    }

    func manifestRequestCode(depotID: UInt32, manifestID: UInt64) async throws -> UInt64 {
        let body = try await call(ContentServerDirectory.getManifestRequestCode,
                                  ContentServerDirectory.manifestRequestCode(appID: WorkshopQuery.appID,
                                                                            depotID: depotID,
                                                                            manifestID: manifestID))
        return ContentServerDirectory.parseManifestRequestCode(body)
    }

    func cdnAuthToken(depotID: UInt32, host: String) async throws -> String? {
        let body = try await call(ContentServerDirectory.getCDNAuthToken,
                                  ContentServerDirectory.authTokenRequest(appID: WorkshopQuery.appID,
                                                                          depotID: depotID,
                                                                          host: host))
        return ContentServerDirectory.parseAuthToken(body)
    }

    func depotDecryptionKey(depotID: UInt32) async throws -> Data {
        let job = nextJobID()
        var header = SteamHeader(steamID: steamID)
        header.jobIDSource = job
        try await send(EMSG: .clientGetDepotDecryptionKey, header: header,
                       body: SteamApps.depotKeyRequest(depotID: depotID, appID: WorkshopQuery.appID))
        let reply = try await awaitJob(job, timeout: 35)
        let (result, key) = SteamApps.parseDepotKey(reply.body)
        guard result == .ok, let key, key.count == 32 || key.count == 16 else {
            throw SteamError.denied("Steam 未授予下载权限：\(result.display)。请确认此账号拥有 Wallpaper Engine。")
        }
        return key
    }

    // MARK: Authentication

    func beginPasswordLogin(account: String, password: String, persistent: Bool) async throws -> LoginChallenge {
        try await openSocket()
        let keyBody = try await call(SteamAuthMessages.getPasswordRSAPublicKey,
                                     SteamAuthMessages.rsaKeyRequest(accountName: account))
        guard let rsa = SteamAuthMessages.parseRSAKey(keyBody) else {
            throw SteamError.auth(.fail)
        }
        guard let encrypted = SteamCrypto.rsaEncryptPKCS1(plaintext: Data(password.utf8),
                                                          modulusHex: rsa.modulus,
                                                          exponentHex: rsa.exponent) else {
            throw SteamError.auth(.fail)
        }
        let encryptedPassword = SteamCrypto.base64WithoutPadding(encrypted)
        let request = SteamAuthMessages.beginRequest(
            accountName: account,
            encryptedPassword: encryptedPassword,
            timestamp: rsa.timestamp,
            deviceName: DeviceIdentity.machineName,
            machineID: DeviceIdentity.machineID,
            persistent: persistent
        )
        let body = try await call(SteamAuthMessages.beginAuthSessionViaCredentials, request)
        let result = SteamAuthMessages.parseBegin(body)
        guard result.clientID != 0 else { throw SteamError.auth(.fail) }

        pendingAuth = PendingAuth(clientID: result.clientID,
                                  requestID: result.requestID,
                                  steamID: result.steamID,
                                  confirmations: result.confirmations,
                                  interval: max(1, result.interval))
        let ordered = Self.sort(result.confirmations)
        return LoginChallenge(confirmations: ordered, primary: ordered.first, steamID: result.steamID)
    }

    private static func sort(_ confirmations: [SteamAuthMessages.Confirmation]) -> [SteamAuthMessages.Confirmation] {
        let order: [SteamAuthMessages.GuardType] = [.none, .deviceConfirmation, .deviceCode, .emailCode,
                                                    .emailConfirmation, .machineToken, .unknown]
        return confirmations.sorted { lhs, rhs in
            (order.firstIndex(of: lhs.type) ?? 99) < (order.firstIndex(of: rhs.type) ?? 99)
        }
    }

    func submitGuardCode(_ code: String) async throws {
        guard let pendingAuth else { throw SteamError.auth(.fail) }
        guard let confirmation = Self.sort(pendingAuth.confirmations).first else {
            throw SteamError.auth(.fail)
        }
        let body = try await call(
            SteamAuthMessages.updateAuthSessionWithSteamGuardCode,
            SteamAuthMessages.guardCodeRequest(clientID: pendingAuth.clientID,
                                               steamID: pendingAuth.steamID,
                                               code: code,
                                               type: confirmation.type)
        )
        _ = body
    }

    /// Polls until Steam hands back a refresh token (device confirmation or
    /// after a guard code). Times out after three minutes.
    func pollAuthorization() async throws -> (accountName: String, refreshToken: String) {
        guard var auth = pendingAuth else { throw SteamError.auth(.fail) }
        let deadline = Date().addingTimeInterval(180)
        var lastError: Error?
        while Date() < deadline {
            try Task.checkCancellation()
            do {
                let body = try await call(SteamAuthMessages.pollAuthSessionStatus,
                                          SteamAuthMessages.pollRequest(clientID: auth.clientID,
                                                                        requestID: auth.requestID),
                                          timeout: 20)
                let result = SteamAuthMessages.parsePoll(body)
                Log.debug("Steam", "poll 字段：\(result.fieldDump)")
                if result.newClientID != 0 {
                    auth.clientID = result.newClientID
                    pendingAuth?.clientID = result.newClientID
                }
                if !result.refreshToken.isEmpty {
                    pendingAuth = nil
                    return (result.accountName, result.refreshToken)
                }
            } catch {
                lastError = error
                if let steamError = error as? SteamError,
                   case .service(_, let result) = steamError,
                   result == .expired || result == .fail {
                    throw SteamError.auth(result)
                }
            }
            try? await Task.sleep(nanoseconds: UInt64(max(1, auth.interval) * 1_000_000_000))
        }
        throw lastError ?? SteamError.timeout
    }

    func cancelAuthorization() {
        pendingAuth = nil
    }
}