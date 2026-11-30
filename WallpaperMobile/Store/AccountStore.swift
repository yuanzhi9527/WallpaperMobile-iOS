import Foundation
import Observation

/// Owns the Steam connection and the stored refresh token.
///
/// Session policy (matches Android):
///   * browsing/discovery works anonymously ("公开浏览"),
///   * downloading and online playback require a real logon,
///   * the refresh token lives in the Keychain (or a protected file when the
///     Keychain is unavailable), never in UserDefaults.
///
/// `phase` must always describe the *real* transport state. The earlier version
/// set `.loggedIn` before awaiting the logon and swallowed its error with `try?`,
/// so the UI claimed "已登录" while `SteamSession.socket` was nil — every query
/// then failed with "尚未连接 Steam".
@MainActor
@Observable
final class AccountStore {
    enum Phase: Equatable {
        case offline
        case connecting
        case anonymous
        case loggedIn
        case failed(String)
    }

    private(set) var phase: Phase = .offline
    private(set) var accountName: String = ""
    private(set) var lastError: String = ""
    private(set) var isRestoring = false
    private(set) var isBusy = false
    /// Cached mirror of `SteamSession.isConnected`, refreshed on every operation
    /// so SwiftUI can show real connectivity without an async read.
    private(set) var socketAlive = false
    /// Last failure seen while starting an online stream (shown in diagnostics).
    private(set) var lastStreamError: String = ""
    private var lastRestoreAttempt = Date.distantPast
    /// The name the user typed; Steam's poll response may omit it.
    private var pendingAccountName = ""

    let session = SteamSession()

    var isLoggedIn: Bool { phase == .loggedIn && socketAlive }
    var canBrowse: Bool { (phase == .loggedIn || phase == .anonymous) && socketAlive }

    var statusTitle: String {
        switch phase {
        case .offline: return "登录"
        case .connecting: return "连接中…"
        case .anonymous: return "公开浏览"
        case .loggedIn: return accountName.isEmpty ? "已登录" : accountName
        case .failed: return "离线"
        }
    }

    var subtitle: String {
        switch phase {
        case .offline: return "未连接 Steam"
        case .connecting: return "正在连接 Steam…"
        case .anonymous: return "公开浏览中"
        case .loggedIn: return socketAlive ? "已连接 Steam" : "与 Steam 的连接已断开"
        case .failed(let message): return message
        }
    }

    // MARK: Lifecycle

    /// Wires the disconnect callback and restores a stored session. Called once
    /// at launch from `AppModel.start()`.
    func activate() async {
        await session.setTransportLostHandler { [weak self] in
            Task { @MainActor in self?.transportLost() }
        }
        await restore()
    }

    private func transportLost() {
        Log.warn("账号", "传输层断开，phase=\(phase)")
        socketAlive = false
        guard phase == .loggedIn || phase == .anonymous else { return }
        if phase == .loggedIn {
            lastError = "与 Steam 的连接已断开，正在重连…"
        }
        phase = .offline
        Task { await self.reconnect() }
    }

    /// Re-establishes whatever session we can: stored token first, anonymous next.
    func reconnect() async {
        guard !isBusy, !isRestoring else { return }
        await refreshSocketState()
        if socketAlive, phase == .loggedIn || phase == .anonymous { return }

        let account = Preferences.lastAccountName
        if let token = KeychainStore.read(account: account) {
            if await attemptTokenLogon(token: token, account: account) { return }
        }
        await browsePublicly(force: true)
    }

    private func refreshSocketState() async {
        let alive = await session.isConnected
        socketAlive = alive
        if !alive, phase == .loggedIn || phase == .anonymous {
            phase = .offline
        }
    }

    // MARK: Session restore

    /// Called once at launch: if a token exists, silently restore the session.
    ///
    /// The token is looked up by a fixed keychain item (not by account name), and
    /// the account name is only used for the logon message, so a missing or
    /// renamed account can no longer hide a valid token.
    func restore() async {
        guard phase == .offline, !isRestoring else { return }
        // Never hammer Steam: a stored token that fails once usually keeps
        // failing until the password is entered again.
        guard Date().timeIntervalSince(lastRestoreAttempt) > 20 else { return }
        lastRestoreAttempt = Date()
        let account = Preferences.lastAccountName
        guard let token = KeychainStore.read(account: account) else { return }
        isRestoring = true
        defer { isRestoring = false }

        // Single attempt during launch: startup must not stall the first screen.
        // Retries happen on foreground (`restoreIfNeeded`) and on any operation
        // that needs the session (`ensureBrowsing`).
        if await attemptTokenLogon(token: token, account: account) { return }
        NSLog("[WallpaperMobile] stored token could not be used: %@", lastError)
    }

    /// Re-attempts a silent restore when the app returns to the foreground.
    func restoreIfNeeded() async {
        guard phase == .offline, !isBusy, !isRestoring else { return }
        guard KeychainStore.hasStoredToken else { return }
        await restore()
        if !socketAlive { await browsePublicly(force: true) }
    }

    @discardableResult
    private func attemptTokenLogon(token: String, account: String) async -> Bool {
        guard !(await session.isAuthenticating) else { return false }
        phase = .connecting
        do {
            // A stale socket left over from the auth flow rejects a second logon,
            // so always start from a clean connection.
            await session.disconnect()
            try await session.logon(token: token, accountName: account)
            accountName = account
            socketAlive = await session.isConnected
            phase = socketAlive ? .loggedIn : .offline
            lastError = socketAlive ? "" : "登录后连接立即断开，请重试。"
            return socketAlive
        } catch {
            phase = .offline
            socketAlive = false
            lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            Log.error("账号", "token 登录失败：\(lastError)")
            return false
        }
    }

    // MARK: Public browsing

    func browsePublicly(force: Bool = false) async {
        guard !(await session.isAuthenticating) else { return }
        if !force, canBrowse { return }
        if !force, phase == .anonymous || phase == .loggedIn { return }
        isBusy = true
        defer { isBusy = false }
        phase = .connecting
        do {
            Log.info("账号", "使用匿名会话浏览")
            await session.disconnect()
            try await session.logonAnonymous()
            socketAlive = await session.isConnected
            phase = socketAlive ? .anonymous : .offline
            lastError = socketAlive ? "" : "连接 Steam 后立即断开，请重试。"
        } catch {
            phase = .offline
            socketAlive = false
            lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// Ensures a usable session before a query. Reconnects when the socket died
    /// while the app was in the background instead of failing the request.
    func ensureBrowsing() async {
        // A password login owns the connection; do not disturb it.
        guard !(await session.isAuthenticating) else { return }
        await refreshSocketState()
        if canBrowse { return }
        if KeychainStore.hasStoredToken {
            await restore()
            if canBrowse { return }
        }
        await browsePublicly(force: true)
    }

    /// Ensures a *logged-in* session before a download or a stream. Returns false
    /// with `lastError` set when only anonymous browsing is possible.
    @discardableResult
    func ensureLoggedIn() async -> Bool {
        await refreshSocketState()
        if isLoggedIn { return true }
        if KeychainStore.hasStoredToken {
            let account = Preferences.lastAccountName
            if let token = KeychainStore.read(account: account),
               await attemptTokenLogon(token: token, account: account) {
                return true
            }
        }
        if !canBrowse {
            await browsePublicly(force: true)
        }
        if lastError.isEmpty {
            lastError = "下载需要登录拥有 Wallpaper Engine 的 Steam 账号。"
        }
        return false
    }

    // MARK: Password login

    func beginLogin(account: String, password: String, persistent: Bool) async throws -> LoginChallenge {
        guard !account.trimmingCharacters(in: .whitespaces).isEmpty, !password.isEmpty else {
            throw SteamError.auth(.invalidPassword)
        }
        isBusy = true
        defer { isBusy = false }
        phase = .connecting
        pendingAccountName = account.trimmingCharacters(in: .whitespaces)
        do {
            let challenge = try await session.beginPasswordLogin(account: account,
                                                                 password: password,
                                                                 persistent: persistent)
            return challenge
        } catch {
            phase = .offline
            socketAlive = false
            lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            throw error
        }
    }

    func submitGuardCode(_ code: String) async throws {
        guard !code.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw SteamError.auth(.invalidLoginAuthCode)
        }
        try await session.submitGuardCode(code.trimmingCharacters(in: .whitespaces))
    }

    /// Waits for the auth session to produce a refresh token, then performs a
    /// real CM logon. Errors are surfaced: a session that cannot log on must not
    /// look like a successful login.
    func completeLogin(persistent: Bool) async throws {
        let result = try await session.pollAuthorization()
        Log.info("账号", "poll 结果：token \(result.refreshToken.count)B 账号名=\(result.accountName.isEmpty ? "(空)" : result.accountName)")
        // Persist before the logon so a crash still leaves a usable token.
        // The typed name is authoritative: the poll response can omit it.
        var name = result.accountName
        if name.isEmpty { name = pendingAccountName }
        if name.isEmpty { name = Preferences.lastAccountName }
        if persistent {
            KeychainStore.save(result.refreshToken, account: name)
        }
        Preferences.lastAccountName = name

        await session.disconnect()
        do {
            try await session.logon(token: result.refreshToken, accountName: name)
        } catch {
            phase = .offline
            socketAlive = false
            lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            // Release the auth lock, otherwise browsing stays blocked forever.
            await session.cancelAuthorization()
            Task { await self.ensureBrowsing() }
            throw error
        }

        accountName = name
        pendingAccountName = ""
        socketAlive = await session.isConnected
        Log.info("账号", "登录完成：\(name) 连接=\(socketAlive)")
        guard socketAlive else {
            phase = .offline
            lastError = "登录成功但连接随即断开，请重试。"
            throw SteamError.transport(lastError)
        }
        phase = .loggedIn
        lastError = ""
    }

    func cancelLogin() async {
        await session.cancelAuthorization()
        pendingAccountName = ""
        phase = canBrowse ? .anonymous : .offline
        if phase == .offline { Task { await self.ensureBrowsing() } }
    }

    // MARK: Diagnostics

    func noteStreamFailure(_ message: String) {
        lastStreamError = message
    }

    /// Human-readable state dump for the account sheet's 诊断 section.
    var diagnosticLines: [String] {
        var lines: [String] = []
        lines.append("连接：\(socketAlive ? "已建立" : "未建立")")
        lines.append("阶段：\(statusTitle)")
        lines.append("账号：\(accountName.isEmpty ? Preferences.lastAccountName : accountName)")
        lines.append("凭据：\(KeychainStore.hasStoredToken ? "已保存" : "未保存")")
        if !KeychainStore.lastErrorDescription.isEmpty {
            lines.append("钥匙串：\(KeychainStore.lastErrorDescription)")
        }
        if !lastError.isEmpty { lines.append("最近错误：\(lastError)") }
        if !lastStreamError.isEmpty { lines.append("在线播放：\(lastStreamError)") }
        return lines
    }

    // MARK: Sign out

    func signOut() async {
        let account = accountName.isEmpty ? Preferences.lastAccountName : accountName
        if !account.isEmpty {
            KeychainStore.delete(account: account)
        }
        Preferences.lastAccountName = ""
        accountName = ""
        lastStreamError = ""
        await session.disconnect()
        socketAlive = false
        phase = .offline
    }
}