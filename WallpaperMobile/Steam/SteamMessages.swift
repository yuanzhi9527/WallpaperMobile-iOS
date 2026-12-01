import Foundation

/// EMsg values used by the port. Names and numbers come from JavaSteam's
/// `EMsg.java` (which mirrors Steam's `enums_clientserver.proto`).
enum EMsg: UInt32 {
    case multi = 1
    case serviceMethod = 146
    case serviceMethodResponse = 147
    case serviceCallFromClient = 151
    case clientHeartbeat = 703
    case clientLogOnResponse = 751
    case clientLoggedOff = 757
    case clientGetDepotDecryptionKey = 5438
    case clientGetDepotDecryptionKeyResponse = 5439
    case clientLogon = 5514
    case clientNewLoginKey = 761
    case clientNewLoginKeyAccepted = 762
    case clientHello = 9805
    case serviceCallFromClientNonAuthed = 9804
}

enum EResult: Int32 {
    case invalid = 0
    case ok = 1
    case fail = 2
    case noConnection = 3
    case invalidPassword = 5
    case loggedInElsewhere = 6
    case invalidProtocolVersion = 7
    case invalidParam = 8
    case fileNotFound = 9
    case busy = 10
    case invalidState = 11
    case invalidName = 12
    case invalidEmail = 13
    case duplicateName = 14
    case accessDenied = 15
    case timeout = 16
    case banned = 17
    case accountNotFound = 18
    case invalidSteamID = 19
    case serviceUnavailable = 20
    case notLoggedOn = 21
    case pending = 22
    case encryptionFailure = 23
    case insufficientPrivilege = 24
    case limitExceeded = 25
    case revoked = 26
    case expired = 27
    case alreadyRedeemed = 28
    case duplicateRequest = 29
    case staleData = 30
    case loggedInElsewhere2 = 31
    case accountLogonDenied = 63
    case invalidLoginAuthCode = 65
    /// 84. Sent when the address has made too many attempts; it deliberately
    /// looks like a credential failure in some code paths, so it must not be
    /// reported as "wrong password".
    case rateLimitExceeded = 84
    case accountLoginDeniedThrottle = 87
    case accountLoginDeniedNeedTwoFactor = 85
    case twoFactorCodeMismatch = 88
    case twoFactorActivationCodeMismatch = 89
    case accountAssociatedToMultiplePartners = 90
    case notModified = 91
    case noMobileDevice = 92
    case timeNotSynced = 93
    case smsCodeFailed = 94
    case accountLimitExceeded = 95
    case accountActivityLimitExceeded = 96
    case phoneActivityLimitExceeded = 97
    case refundToWallet = 98
    case emailSendFailure = 99
    case notSettled = 100
    case needCaptcha = 101
    case gsltDenied = 102
    case gsOwnerDenied = 103
    case invalidItemType = 104
    case gsExpired = 105
    case gsltExpired = 106
    case serviceReadOnly = 107
    case suspended = 108
    case cancelled = 109
    case parentalControlRestricted = 110
    case familyGroupLocked = 111
    case noLauncherAccess = 112
    case temporaryServiceUnavailable = 113
    case rateLimitExceeded114 = 114

    var isSuccess: Bool { self == .ok }

    var display: String {
        switch self {
        case .ok: return "成功"
        case .fail: return "请求失败"
        case .invalidPassword: return "账号或密码不正确"
        case .loggedInElsewhere: return "账号已在其他地方登录"
        case .accessDenied: return "没有访问权限"
        case .timeout: return "Steam 请求超时"
        case .notLoggedOn: return "尚未登录 Steam"
        case .revoked: return "登录凭据已失效，请重新登录"
        case .expired: return "登录凭据已过期，请重新登录"
        case .twoFactorCodeMismatch: return "上一个验证码不正确，请重新输入。"
        case .invalidLoginAuthCode: return "上一个验证码不正确，请重新输入。"
        case .duplicateRequest: return "请求已处理"
        case .rateLimitExceeded: return "操作过于频繁，请稍后再试"
        case .serviceUnavailable, .temporaryServiceUnavailable: return "Steam 服务暂时不可用"
        case .accountLoginDeniedThrottle: return "登录尝试过于频繁，请稍后再试"
        default: return "Steam 返回错误（\(rawValue)）"
        }
    }
}

/// CMsgProtoBufHeader — field numbers verified against
/// `steammessages_base.proto`.
struct SteamHeader {
    var steamID: UInt64 = 0
    var sessionID: Int32 = 0
    var jobIDSource: UInt64 = UInt64.max
    var jobIDTarget: UInt64 = UInt64.max
    var targetJobName: String = ""
    var eresult: Int32 = 2
    var errorMessage: String = ""

    func encode() -> Data {
        var w = ProtoWriter()
        if steamID != 0 { w.fixed64(1, steamID) }
        if sessionID != 0 { w.int(2, sessionID) }
        if jobIDSource != UInt64.max { w.fixed64(10, jobIDSource) }
        if jobIDTarget != UInt64.max { w.fixed64(11, jobIDTarget) }
        if !targetJobName.isEmpty { w.string(12, targetJobName) }
        if eresult != 2 { w.int(13, eresult) }
        if !errorMessage.isEmpty { w.string(14, errorMessage) }
        return w.data
    }

    static func decode(_ data: Data) -> SteamHeader {
        let r = ProtoReader(data)
        var header = SteamHeader()
        header.steamID = r.fixed64(1) ?? 0
        header.sessionID = r.int32(2) ?? 0
        header.jobIDSource = r.fixed64(10) ?? UInt64.max
        header.jobIDTarget = r.fixed64(11) ?? UInt64.max
        header.targetJobName = r.string(12) ?? ""
        header.eresult = r.int32(13) ?? 2
        header.errorMessage = r.string(14) ?? ""
        return header
    }
}

/// Envelope: `u32 emsg|0x80000000`, `u32 headerLength`, header, body.
struct SteamPacket {
    var msg: UInt32
    var header: SteamHeader
    var body: Data

    static let protoFlag: UInt32 = 0x8000_0000

    static func decode(_ data: Data) -> SteamPacket? {
        guard data.count >= 8 else { return nil }
        let bytes = [UInt8](data)
        let raw = UInt32(bytes[0]) | UInt32(bytes[1]) << 8 | UInt32(bytes[2]) << 16 | UInt32(bytes[3]) << 24
        let headerLength = Int(UInt32(bytes[4]) | UInt32(bytes[5]) << 8 | UInt32(bytes[6]) << 16 | UInt32(bytes[7]) << 24)
        guard 8 + headerLength <= bytes.count else { return nil }
        let headerData = Data(bytes[8..<(8 + headerLength)])
        let body = Data(bytes[(8 + headerLength)...])
        return SteamPacket(msg: raw & ~protoFlag, header: SteamHeader.decode(headerData), body: body)
    }

    static func encode(msg: EMsg, header: SteamHeader, body: Data) -> Data {
        let headerData = header.encode()
        var out = Data()
        let raw = msg.rawValue | protoFlag
        let length = UInt32(headerData.count)
        withUnsafeBytes(of: raw.littleEndian) { out.append(contentsOf: $0) }
        withUnsafeBytes(of: length.littleEndian) { out.append(contentsOf: $0) }
        out.append(headerData)
        out.append(body)
        return out
    }
}

// MARK: - Logon

enum SteamLogon {
    static let protocolVersion: UInt32 = 65_581
    /// Anonymous SteamID: universe public (1), account type anon user (10).
    static let anonymousSteamID: UInt64 = (1 << 56) | (10 << 52)
    /// Individual account, public universe, desktop instance:
    /// `new SteamID(0, 1, Universe.Public, EAccountType.Individual)`.
    ///
    /// `CMsgClientLogon` must carry this in the proto header for Steam to
    /// treat the message as a credential logon. With a zero steamid it answers
    /// the generic `invalidPassword` *without* `eresult_extended`, which is
    /// exactly the response that kept this login failing.
    static let individualSteamID: UInt64 = (1 << 56) | (1 << 52) | (1 << 32)
    /// `EOSType.IOSUnknown` (-600) encoded as an unsigned varint, matching how
    /// Steam sends negative macOS/iOS OSType values.
    static let osTypeIOS: UInt32 = 0xFFFF_FDA8

    static func hello() -> Data {
        var w = ProtoWriter()
        w.uint(1, UInt64(protocolVersion))
        return w.data
    }

    static func anonymousLogon(machineID: Data) -> (header: SteamHeader, body: Data) {
        var header = SteamHeader()
        header.steamID = anonymousSteamID
        var w = ProtoWriter()
        w.uint(1, UInt64(protocolVersion))
        w.uint(7, UInt64(osTypeIOS))
        w.string(6, "english")
        w.bytes(30, machineID)
        return (header, w.data)
    }

    static func tokenLogon(accountName: String, accessToken: String, loginID: UInt32,
                           machineID: Data, machineName: String, cellID: UInt32,
                           includeAccountName: Bool = true,
                           tokenField: Int = 108,
                           clientInstanceID: UInt64? = nil) -> (header: SteamHeader, body: Data) {
        var header = SteamHeader()
        header.steamID = individualSteamID
        var w = ProtoWriter()
        w.uint(1, UInt64(protocolVersion))
        // obfuscated_private_ip.v4 — LoginID obfuscates the client instance.
        var ip = ProtoWriter()
        ip.fixed32(1, loginID)
        w.message(11, ip.data)
        w.uint(2, UInt64(loginID))
        w.uint(3, UInt64(cellID))
        w.uint(5, 1771)
        w.string(6, "english")
        w.uint(7, UInt64(osTypeIOS))
        // Steam answers invalidPassword when it sees an account name but no usable
        // credential, so the account name and should_remember_password can be sent
        // together or omitted together; both shapes are worth trying.
        if includeAccountName {
            w.bool(8, true)
        }
        w.bytes(30, machineID)
        if includeAccountName {
            w.string(50, accountName)
        }
        w.string(96, machineName)
        w.bool(102, true)
        if let clientInstanceID {
            w.uint(100, clientInstanceID)
        }
        w.string(tokenField, accessToken)
        return (header, w.data)
    }

    /// Field names for `CMsgClientLogon`, used by the diagnostic dump.
    static let logonRequestNames: [Int: String] = [
        1: "protocol_version", 2: "obf_private_ip", 3: "cell_id",
        4: "last_session_id", 5: "client_package_version", 6: "client_language",
        7: "client_os_type", 8: "should_remember_password", 9: "wine_version",
        11: "obfuscated_private_ip", 22: "client_supplied_steamid",
        30: "machine_id", 31: "launcher_type", 41: "steam2_auth_ticket",
        42: "email_address", 50: "account_name", 51: "password",
        52: "game_server_token", 60: "login_key", 70: "was_converted",
        80: "anon_user_target", 81: "resolved_steamid", 84: "auth_code",
        85: "otp_type", 86: "otp_value", 87: "otp_identifier",
        90: "sony_psn_ticket", 94: "game_server_app_id",
        96: "machine_name", 97: "machine_name_userchosen", 102: "supports_rate_limit",
        103: "web_logon_nonce", 108: "access_token", 111: "gaming_device_type"
    ]

    /// Fields that must never be written to the log.
    static let logonSecretFields: Set<Int> = [30, 41, 51, 52, 60, 84, 90, 103, 108]

    /// Field names for `CMsgClientLogonResponse`.
    static let logonResponseNames: [Int: String] = [
        1: "eresult", 2: "legacy_heartbeat", 3: "heartbeat_seconds",
        4: "deprecated_public_ip", 6: "account_flags", 7: "cell_id",
        8: "email_domain", 9: "cell_id_ping_threshold", 10: "eresult_extended",
        11: "webapi_authenticate_user_nonce", 12: "vanity_url",
        13: "client_supplied_steamid", 20: "client_supplied_steamid2",
        21: "token_id", 22: "force_password_reset"
    ]

    /// `CMsgClientLogon` with a password, the way the desktop client does it.
    ///
    /// 1 protocol_version, 2 obfuscated ip, 3 cell_id, 5 client package version,
    /// 6 language, 7 os type, 8 should_remember_password, 30 machine_id,
    /// 50 account_name, 51 password, 84 auth_code (Steam Guard),
    /// 96 machine_name, 102 supports_rate_limit_response.
    static func passwordLogon(accountName: String, password: String, authCode: String?,
                              loginID: UInt32, machineID: Data, machineName: String,
                              cellID: UInt32, rememberPassword: Bool) -> (header: SteamHeader, body: Data) {
        var header = SteamHeader()
        // Not zero: a zero steamid makes Steam reject the logon without ever
        // evaluating the credentials.
        header.steamID = individualSteamID
        var w = ProtoWriter()
        w.uint(1, UInt64(protocolVersion))
        var ip = ProtoWriter()
        ip.fixed32(1, loginID)
        w.message(11, ip.data)
        w.uint(2, UInt64(loginID))
        w.uint(3, UInt64(cellID))
        w.uint(5, 1771)
        w.string(6, "english")
        w.uint(7, UInt64(osTypeIOS))
        w.bool(8, rememberPassword)
        w.bytes(30, machineID)
        w.string(50, accountName)
        w.string(51, password)
        if let authCode, !authCode.isEmpty {
            w.string(84, authCode)
        }
        w.string(96, machineName)
        w.bool(102, true)
        return (header, w.data)
    }

    /// `CMsgClientLogon` using a remembered `login_key` (field 60). This is what
    /// automatic login sends: no password, no auth-v2 token.
    static func loginKeyLogon(accountName: String, loginKey: String, loginID: UInt32,
                              machineID: Data, machineName: String,
                              cellID: UInt32) -> (header: SteamHeader, body: Data) {
        var header = SteamHeader()
        header.steamID = individualSteamID
        var w = ProtoWriter()
        w.uint(1, UInt64(protocolVersion))
        var ip = ProtoWriter()
        ip.fixed32(1, loginID)
        w.message(11, ip.data)
        w.uint(2, UInt64(loginID))
        w.uint(3, UInt64(cellID))
        w.uint(5, 1771)
        w.string(6, "english")
        w.uint(7, UInt64(osTypeIOS))
        w.bool(8, true)
        w.bytes(30, machineID)
        w.string(50, accountName)
        w.string(60, loginKey)
        w.string(96, machineName)
        w.bool(102, true)
        return (header, w.data)
    }

    /// `CMsgClientNewLoginKey`: 1 unique_id, 2 login_key.
    static func parseNewLoginKey(_ data: Data) -> (uniqueID: UInt32, loginKey: String) {
        let r = ProtoReader(data)
        return (UInt32(truncatingIfNeeded: r.uint(1) ?? 0), r.string(2) ?? "")
    }

    /// `CMsgClientNewLoginKeyAccepted`: 1 unique_id.
    static func newLoginKeyAccepted(uniqueID: UInt32) -> Data {
        var w = ProtoWriter()
        w.uint(1, UInt64(uniqueID))
        return w.data
    }

    struct LogonResult {
        var result: EResult
        var cellID: UInt32
        var heartbeatSeconds: Int32
        var steamID: UInt64
        /// Set when Steam wants an emailed Steam Guard code.
        var emailDomain: String
    }

    static func parseLogonResponse(_ data: Data) -> LogonResult {
        let r = ProtoReader(data)
        return LogonResult(
            result: EResult(rawValue: r.int32(1) ?? 0) ?? .fail,
            cellID: UInt32(truncatingIfNeeded: r.uint(7) ?? 0),
            heartbeatSeconds: r.int32(3) ?? 0,
            steamID: r.uint(20) ?? 0,
            emailDomain: r.string(8) ?? ""
        )
    }
}

// MARK: - Workshop

/// `PublishedFileDetails` (partial: everything the UI needs).
struct SteamPublishedFile {
    var item: WorkshopItem
    var consumerAppID: UInt32 = 0

    static func parse(_ data: Data) -> SteamPublishedFile? {
        let r = ProtoReader(data)
        guard let id = r.uint(2), id != 0 else { return nil }
        var item = WorkshopItem(id: id)
        item.title = r.string(16) ?? ""
        item.descriptionText = r.string(17) ?? ""
        item.shortDescription = r.string(18) ?? ""
        item.previewURL = r.string(11) ?? r.string(45) ?? ""
        item.fileURL = r.string(10) ?? ""
        item.fileSize = r.uint(8) ?? 0
        item.contentHandle = r.fixed64(14) ?? r.uint(14) ?? 0
        item.creator = r.fixed64(3) ?? 0
        item.banned = r.bool(28)
        item.visibility = Int(r.uint(21) ?? 0)
        item.subscriptions = Int(r.uint(36) ?? 0)
        item.views = Int(r.uint(42) ?? 0)
        if let created = r.uint(19), created > 0 {
            item.timeCreated = Date(timeIntervalSince1970: TimeInterval(created))
        }
        if let updated = r.uint(20), updated > 0 {
            item.timeUpdated = Date(timeIntervalSince1970: TimeInterval(updated))
        }
        item.tags = r.messages(52).compactMap { $0.string(1) }
        if let votes = r.message(55) {
            item.score = Double(votes.float(1) ?? 0)
            item.votesUp = Int(votes.uint(2) ?? 0)
            item.votesDown = Int(votes.uint(3) ?? 0)
        }
        item.type = typeName(fileType: UInt32(truncatingIfNeeded: r.uint(34) ?? 0), tags: item.tags)
        return SteamPublishedFile(item: item, consumerAppID: UInt32(truncatingIfNeeded: r.uint(5) ?? 0))
    }

    /// The workshop item's `file_type` is 0 for every Wallpaper Engine item, so
    /// the type really comes from the tags (`Video`, `Scene`, `Web`).
    static func typeName(fileType: UInt32, tags: [String]) -> String {
        for candidate in ["Video", "Scene", "Web", "Application"] where tags.contains(candidate) {
            return candidate
        }
        return ""
    }

    /// Filter used by the Android client: valid result, right consumer app.
    var isValid: Bool {
        item.id != 0 && !item.banned && (item.type.isEmpty || item.type != "Application")
    }
}

enum WorkshopQueryWire {
    static func build(_ query: WorkshopQuery) -> Data {
        var w = ProtoWriter()
        w.uint(1, UInt64(query.sort.wireValue))          // query_type
        w.uint(2, UInt64(max(1, query.page)))            // page
        w.uint(3, UInt64(WorkshopQuery.pageSize))        // numperpage
        w.uint(4, UInt64(WorkshopQuery.appID))           // creator_appid
        w.uint(5, UInt64(WorkshopQuery.appID))           // appid
        for tag in query.required { w.string(6, tag) }
        for tag in query.excluded { w.string(7, tag) }
        w.bool(8, true)                                  // match_all_tags
        let text = query.searchText
        if !text.isEmpty { w.string(11, text) }
        w.uint(12, 0)                                    // filetype: all
        if let range = query.createdRange {
            var rangeWriter = ProtoWriter()
            rangeWriter.uint(1, UInt64(clamping: range.start))
            rangeWriter.uint(2, UInt64(clamping: range.end))
            w.message(44, rangeWriter.data)
        } else if query.days > 0 {
            w.uint(14, UInt64(min(365, max(1, query.days))))
        }
        w.bool(17, true)                                 // return_vote_data
        w.bool(18, true)                                 // return_tags
        w.bool(20, true)                                 // return_previews
        w.bool(22, true)                                 // return_short_description
        w.uint(33, 6)                                    // language: schinese
        w.bool(37, true)                                 // return_details
        w.bool(38, true)                                 // strip_description_bbcode
        return w.data
    }

    struct Page {
        var total: UInt32
        var items: [WorkshopItem]
        var nextCursor: String
    }

    static func parse(_ data: Data) -> Page {
        let r = ProtoReader(data)
        let total = UInt32(truncatingIfNeeded: r.uint(1) ?? 0)
        let items: [WorkshopItem] = r.messages(2).compactMap { raw -> WorkshopItem? in
            guard let parsed = SteamPublishedFile.parse(raw.raw) else { return nil }
            // Android keeps only valid items belonging to Wallpaper Engine.
            guard parsed.consumerAppID == 0 || parsed.consumerAppID == WorkshopQuery.appID else { return nil }
            guard !parsed.item.banned else { return nil }
            return parsed.item
        }
        return Page(total: total, items: items, nextCursor: r.string(3) ?? "")
    }

    static func detailsRequest(_ id: UInt64) -> Data {
        var w = ProtoWriter()
        w.fixed64(1, id)
        w.bool(2, true)     // includetags
        w.bool(15, true)    // strip_description_bbcode
        w.int(12, 6)        // language
        w.uint(14, UInt64(WorkshopQuery.appID))
        return w.data
    }

    static func detailsResponse(_ data: Data) -> WorkshopItem? {
        let r = ProtoReader(data)
        guard let first = r.messages(1).first else { return nil }
        return SteamPublishedFile.parse(first.raw)?.item
    }

    static func voteRequest(_ id: UInt64, up: Bool) -> Data {
        var w = ProtoWriter()
        w.uint(1, id)
        w.bool(2, up)
        return w.data
    }

    static func userVoteRequest(_ id: UInt64) -> Data {
        var w = ProtoWriter()
        w.fixed64(1, id)
        return w.data
    }

    /// Returns true for up-vote, false for down-vote, nil when undecided.
    static func userVoteResponse(_ data: Data) -> Bool? {
        let r = ProtoReader(data)
        for summary in r.messages(1) {
            guard summary.fixed64(1) != nil else { continue }
            if summary.bool(2) { return true }
            if summary.bool(3) { return false }
            return nil
        }
        return nil
    }
}

// MARK: - Comments

struct WorkshopComment: Identifiable, Hashable {
    var id: UInt64
    var author: UInt64
    var timestamp: Date
    var text: String
    var upvotes: Int
    var authorName: String = ""
}

enum WorkshopComments {
    static let method = "Community.GetCommentThread#1"
    static let publishedFilePublicThread: Int32 = 5

    static func request(creator: UInt64, itemID: UInt64, start: Int, count: Int) -> Data {
        var w = ProtoWriter()
        w.fixed64(1, creator)
        w.int(2, publishedFilePublicThread)
        w.fixed64(3, itemID)
        w.uint(6, UInt64(max(0, start)))
        w.uint(7, UInt64(max(1, min(50, count))))
        return w.data
    }

    struct Page {
        var comments: [WorkshopComment]
        var total: Int
        var start: Int
        var hasMore: Bool { start + comments.count < total }
    }

    static func parse(_ data: Data, requestedStart: Int) -> Page {
        let r = ProtoReader(data)
        var comments: [WorkshopComment] = []
        for raw in r.messages(1) {
            let c = ProtoReader(raw.raw)
            let text = plain(c.string(4) ?? "")
            let hidden = c.bool(6) || c.bool(7) || c.bool(8)
            guard !hidden, !text.isEmpty else { continue }
            comments.append(WorkshopComment(
                id: c.fixed64(1) ?? 0,
                author: c.fixed64(2) ?? 0,
                timestamp: Date(timeIntervalSince1970: TimeInterval(c.uint(3) ?? 0)),
                text: text,
                upvotes: Int(c.uint(5) ?? 0)
            ))
        }
        let start = Int(r.uint(5) ?? UInt64(requestedStart))
        let total = max(Int(r.uint(7) ?? 0), start + comments.count)
        return Page(comments: comments, total: total, start: start)
    }

    private static let quotePattern = try? NSRegularExpression(pattern: "(?is)\\[quote(=[^\\]]*)?\\].*?\\[/quote\\]")
    private static let tagPattern = try? NSRegularExpression(
        pattern: "(?i)\\[/?(b|i|u|s|strike|spoiler|h1|h2|h3|url(=[^\\]]*)?|noparse|code|list|olist|\\*|hr|img)\\]")
    private static let emoticonPattern = try? NSRegularExpression(pattern: ":[A-Za-z0-9_]{2,32}:")

    /// Strips Steam BBCode the same way `WorkshopComments.plain` does.
    static func plain(_ text: String) -> String {
        var result = text
        for pattern in [quotePattern, tagPattern, emoticonPattern] {
            guard let pattern else { continue }
            result = pattern.stringByReplacingMatches(
                in: result,
                range: NSRange(result.startIndex..., in: result),
                withTemplate: "")
        }
        result = result
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func webURL(creator: UInt64, itemID: UInt64) -> URL? {
        URL(string: "https://steamcommunity.com/comment/PublishedFile_Public/render/\(creator)/\(itemID)/")
    }
}

// MARK: - Content servers

enum ContentServerDirectory {
    static let getServers = "ContentServerDirectory.GetServersForSteamPipe#1"
    static let getManifestRequestCode = "ContentServerDirectory.GetManifestRequestCode#1"
    static let getCDNAuthToken = "ContentServerDirectory.GetCDNAuthToken#1"

    struct Server: Hashable {
        var host: String
        var type: String
        var httpsSupport: String
        var cellID: Int32
    }

    static func serversRequest(cellID: UInt32, maxServers: Int = 12) -> Data {
        var w = ProtoWriter()
        w.uint(1, UInt64(cellID))
        w.uint(2, UInt64(maxServers))
        return w.data
    }

    static func parseServers(_ data: Data) -> [Server] {
        let r = ProtoReader(data)
        return r.messages(1).compactMap { entry in
            let type = entry.string(1) ?? ""
            guard type == "CDN" || type == "SteamCache" else { return nil }
            let https = entry.string(12) ?? "none"
            guard https != "none" else { return nil }
            let vhost = entry.string(9) ?? ""
            let host = entry.string(8) ?? ""
            let chosen = vhost.isEmpty ? host : vhost
            guard !chosen.isEmpty else { return nil }
            return Server(host: chosen, type: type, httpsSupport: https, cellID: entry.int32(3) ?? 0)
        }
    }

    static func manifestRequestCode(appID: UInt32, depotID: UInt32, manifestID: UInt64) -> Data {
        var w = ProtoWriter()
        w.uint(1, UInt64(appID))
        w.uint(2, UInt64(depotID))
        w.uint(3, manifestID)
        return w.data
    }

    static func parseManifestRequestCode(_ data: Data) -> UInt64 {
        ProtoReader(data).uint(1) ?? 0
    }

    static func authTokenRequest(appID: UInt32, depotID: UInt32, host: String) -> Data {
        var w = ProtoWriter()
        w.uint(1, UInt64(depotID))
        w.string(2, host)
        w.uint(3, UInt64(appID))
        return w.data
    }

    static func parseAuthToken(_ data: Data) -> String? {
        let token = ProtoReader(data).string(1) ?? ""
        return token.isEmpty ? nil : token
    }
}

enum SteamApps {
    static let depotKeyRequestMsg = EMsg.clientGetDepotDecryptionKey
    static let depotKeyResponseMsg = EMsg.clientGetDepotDecryptionKeyResponse

    static func depotKeyRequest(depotID: UInt32, appID: UInt32) -> Data {
        var w = ProtoWriter()
        w.uint(1, UInt64(depotID))
        w.uint(2, UInt64(appID))
        return w.data
    }

    static func parseDepotKey(_ data: Data) -> (result: EResult, key: Data?) {
        let r = ProtoReader(data)
        let result = EResult(rawValue: r.int32(1) ?? 0) ?? .fail
        return (result, r.data(3))
    }
}

// MARK: - Authentication

enum SteamAuthMessages {
    static let getPasswordRSAPublicKey = "Authentication.GetPasswordRSAPublicKey#1"
    static let beginAuthSessionViaCredentials = "Authentication.BeginAuthSessionViaCredentials#1"
    static let updateAuthSessionWithSteamGuardCode = "Authentication.UpdateAuthSessionWithSteamGuardCode#1"
    static let pollAuthSessionStatus = "Authentication.PollAuthSessionStatus#1"

    static let websiteID = "Client"
    static let platformSteamClient: Int32 = 1
    static let persistencePersistent: Int32 = 1
    static let persistenceEphemeral: Int32 = 2

    enum GuardType: Int32 {
        case unknown = 0
        case none = 1
        case emailCode = 2
        case deviceCode = 3
        case deviceConfirmation = 4
        case emailConfirmation = 5
        case machineToken = 6

        var title: String {
            switch self {
            case .emailCode: return "邮件验证码"
            case .deviceCode: return "Steam Guard 验证码"
            default: return "Steam Guard"
            }
        }
    }

    struct Confirmation {
        var type: GuardType
        var message: String
    }

    static func rsaKeyRequest(accountName: String) -> Data {
        var w = ProtoWriter()
        w.string(1, accountName)
        return w.data
    }

    struct RSAKey {
        var modulus: String
        var exponent: String
        var timestamp: UInt64
    }

    static func parseRSAKey(_ data: Data) -> RSAKey? {
        let r = ProtoReader(data)
        guard let modulus = r.string(1), let exponent = r.string(2), !modulus.isEmpty, !exponent.isEmpty else {
            return nil
        }
        return RSAKey(modulus: modulus, exponent: exponent, timestamp: r.uint(3) ?? 0)
    }

    static func beginRequest(accountName: String, encryptedPassword: String, timestamp: UInt64,
                             deviceName: String, machineID: Data, persistent: Bool) -> Data {
        var w = ProtoWriter()
        w.string(2, accountName)
        w.string(3, encryptedPassword)
        w.uint(4, timestamp)
        w.bool(5, persistent)
        w.int(6, platformSteamClient)
        w.int(7, persistent ? persistencePersistent : persistenceEphemeral)
        w.string(8, websiteID)
        var device = ProtoWriter()
        device.string(1, deviceName)
        device.int(2, platformSteamClient)
        device.int(3, Int32(bitPattern: SteamLogon.osTypeIOS))
        device.bytes(6, machineID)
        w.message(9, device.data)
        return w.data
    }

    struct BeginResult {
        var clientID: UInt64
        var requestID: Data
        var interval: Double
        var steamID: UInt64
        var confirmations: [Confirmation]
    }

    static func parseBegin(_ data: Data) -> BeginResult {
        let r = ProtoReader(data)
        let confirmations = r.messages(4).map {
            Confirmation(type: GuardType(rawValue: $0.int32(1) ?? 0) ?? .unknown,
                         message: $0.string(2) ?? "")
        }
        return BeginResult(
            clientID: r.uint(1) ?? 0,
            requestID: r.data(2) ?? Data(),
            interval: Double(r.float(3) ?? 5),
            steamID: r.uint(5) ?? 0,
            confirmations: confirmations
        )
    }

    static func guardCodeRequest(clientID: UInt64, steamID: UInt64, code: String, type: GuardType) -> Data {
        var w = ProtoWriter()
        w.uint(1, clientID)
        w.fixed64(2, steamID)
        w.string(3, code)
        w.int(4, type.rawValue)
        return w.data
    }

    static func pollRequest(clientID: UInt64, requestID: Data) -> Data {
        var w = ProtoWriter()
        w.uint(1, clientID)
        w.bytes(2, requestID)
        return w.data
    }

    static let generateAccessToken = "Authentication.GenerateAccessTokenForApp#1"

    /// CAuthentication_AccessToken_GenerateForApp_Request:
    /// 1 refresh_token, 2 steamid, 3 renewal_type.
    ///
    /// Needed because the tokens PollAuthSessionStatus returns are not accepted
    /// by CMsgClientLogon; this call mints a token with aud:["client"].
    static func generateAccessTokenRequest(refreshToken: String, steamID: UInt64,
                                           renewalType: Int32 = 1) -> Data {
        var w = ProtoWriter()
        w.string(1, refreshToken)
        w.fixed64(2, steamID)
        w.int(3, renewalType)
        return w.data
    }

    /// CAuthentication_AccessToken_GenerateForApp_Response: 1 access_token, 2 refresh_token.
    static func parseAccessToken(_ data: Data) -> (accessToken: String, refreshToken: String) {
        let r = ProtoReader(data)
        return (r.string(1) ?? "", r.string(2) ?? "")
    }

    struct PollResult {
        var newClientID: UInt64
        var refreshToken: String
        var accessToken: String
        var accountName: String
        /// Every token-shaped field, most likely first.
        var candidates: [ProtoReader.TextField] = []
        /// Field/length inventory for the log (never the values).
        var inventory: String = ""
    }

    /// Field numbers for the token have moved between Steam client versions,
    /// and a wrong field yields a token that fails to log on. Read the two
    /// plausible fields and let the caller try them in order.
    static func parsePoll(_ data: Data) -> PollResult {
        let r = ProtoReader(data)
        let fields = ProtoReader.textFields(data)
        // Prefer the documented fields, then everything else by field order.
        let preferred = [3, 2, 4, 5, 7, 8]
        var ordered: [ProtoReader.TextField] = []
        var seen = Set<String>()
        for number in preferred {
            for field in fields where field.field == number && !seen.contains(field.value) {
                seen.insert(field.value)
                ordered.append(field)
            }
        }
        for field in fields where !seen.contains(field.value) {
            seen.insert(field.value)
            ordered.append(field)
        }
        return PollResult(
            newClientID: r.uint(1) ?? 0,
            refreshToken: r.string(3) ?? "",
            accessToken: r.string(2) ?? r.string(4) ?? "",
            accountName: r.string(6) ?? "",
            candidates: ordered,
            inventory: ProtoReader.fieldSummary(data)
        )
    }
}