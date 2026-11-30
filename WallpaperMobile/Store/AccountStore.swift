import Foundation
import Observation

/// Owns the Steam connection and the stored refresh token.
///
/// Session policy (matches Android):
///   * browsing/discovery works anonymously ("公开浏览"),
///   * downloading and online playback require a real logon,
///   * the refresh token lives in the protected store, never in UserDefaults.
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
    /// Last failure seen while starting an online stream (shown in diagnostics).
    private(set) var lastStreamError: String = ""

    let session = SteamSession()

    var isLoggedIn: Bool { phase == .loggedIn }
    var canBrowse: Bool { phase == .loggedIn || phase == .anonymous }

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
        case .loggedIn: return "已连接 Steam"
        case .failed(let message): return message
        }
    }

    // MARK: Session restore (automatic login)

    /// Called once at launch: if a token exists, silently restore the session.
    func restore() async {
        guard phase == .offline else { return }
        let account = Preferences.lastAccountName
        guard let token = KeychainStore.read(account: account) else { return }
        isRestoring = true
        defer { isRestoring = false }
        await connect(using: token, account: account, silent: true)
    }

    /// Re-attempts a silent restore when the app returns to the foreground.
    func restoreIfNeeded() async {
        guard phase == .offline, !isBusy, !isRestoring else { return }
        guard KeychainStore.read(account: Preferences.lastAccountName) != nil else { return }
        await restore()
    }

    private func connect(using token: String, account: String, silent: Bool) async {
        phase = .connecting
        do {
            try await session.logon(token: token, accountName: account)
            accountName = account
            phase = .loggedIn
            lastError = ""
            Log.info("账号", "自动登录成功：\(account)")
        } catch {
            phase = .offline
            lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            Log.warn("账号", "自动登录失败：\(lastError)")
            if !silent {
                KeychainStore.delete(account: account)
            }
        }
    }

    // MARK: Public browsing

    func browsePublicly() async {
        guard phase != .anonymous && phase != .loggedIn else { return }
        isBusy = true
        defer { isBusy = false }
        phase = .connecting
        do {
            try await session.logonAnonymous()
            phase = .anonymous
            lastError = ""
        } catch {
            phase = .offline
            lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            Log.warn("账号", "匿名浏览失败：\(lastError)")
        }
    }

    /// Ensures any session (anonymous or logged in) exists before a query.
    func ensureBrowsing() async {
        guard !canBrowse else { return }
        await browsePublicly()
    }

    // MARK: Password login

    func beginLogin(account: String, password: String, persistent: Bool) async throws -> LoginChallenge {
        guard !account.trimmingCharacters(in: .whitespaces).isEmpty, !password.isEmpty else {
            throw SteamError.auth(.invalidPassword)
        }
        isBusy = true
        defer { isBusy = false }
        phase = .connecting
        do {
            let challenge = try await session.beginPasswordLogin(account: account,
                                                                 password: password,
                                                                 persistent: persistent)
            return challenge
        } catch {
            phase = .offline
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
    /// real CM logon.
    ///
    /// Two candidate tokens are tried in order because the poll response's
    /// field layout has been observed to differ; whichever logs on is the one
    /// we persist. The winner is logged so the mapping stops being a guess.
    func completeLogin(persistent: Bool) async throws {
        let result = try await session.pollAuthorization()
        let name = result.accountName

        // First: ask Steam what these tokens actually are. ud decides whether
        // CMsgClientLogon can accept them at all, and that is the one fact we have
        // not been able to see from the device until now.
        for candidate in result.candidates.prefix(2) {
            let description = await SteamTokenInspector.describe(candidate.value)
            Log.info("账号", "token field=\(candidate.field) \(candidate.length)B → \(description)")
        }

        // Then try the remaining plausible shapes. ccess_token is documented at
        // field 108; one working implementation puts it at 111, and a real Steam
        // client also sends client_instance_id.
        let shapes: [(field: Int, instanceID: Bool, label: String)] = [
            (111, false, "field111"),
            (108, true, "field108+instance")
        ]
        var lastFailure: Error?
        for candidate in result.candidates.prefix(2) {
            for shape in shapes {
                do {
                    try await session.logon(token: candidate.value,
                                            accountName: name,
                                            includeAccountName: true,
                                            tokenField: shape.field,
                                            clientInstanceID: shape.instanceID ? UInt64.random(in: 1...UInt64.max) : nil)
                    if persistent {
                        KeychainStore.save(candidate.value, account: name)
                    }
                    Preferences.lastAccountName = name
                    accountName = name
                    phase = .loggedIn
                    lastError = ""
                    Log.info("账号", "登录成功 field=\(candidate.field) \(candidate.length)B \(shape.label)")
                    return
                } catch {
                    lastFailure = error
                    lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                    Log.warn("账号", "失败 field=\(candidate.field) \(candidate.length)B \(shape.label)：\(lastError)")
                }
            }
        }
        phase = .offline
        throw lastFailure ?? SteamError.auth(.fail)
    }

    func cancelLogin() async {
        await session.cancelAuthorization()
        phase = canBrowse ? .anonymous : .offline
    }

    // MARK: Diagnostics

    func noteStreamFailure(_ message: String) {
        lastStreamError = message
    }

    /// Human-readable state dump for the account sheet's 诊断 section.
    var diagnosticLines: [String] {
        var lines: [String] = []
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
        phase = .offline
    }
}