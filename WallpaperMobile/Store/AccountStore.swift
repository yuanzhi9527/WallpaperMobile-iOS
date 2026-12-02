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
    /// Credentials of an in-flight login, so the guard-code step can finish it.
    private var pendingAccount: String = ""
    /// Kept only for the duration of a login, so the fallback shapes can be
    /// tried in the same run. Cleared on success, failure and sign-out.
    private var pendingPasswordCopy: String = ""
    private var pendingPersistent: Bool = true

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
        guard let token = KeychainStore.read(account: account), !account.isEmpty else { return }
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

    /// Automatic login with the stored token.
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
        pendingAccount = account
        pendingPersistent = persistent
        pendingPasswordCopy = password
        do {
            let challenge = try await session.beginPasswordLogin(account: account,
                                                                 password: password,
                                                                 persistent: persistent)
            return challenge
        } catch {
            phase = .offline
            lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            Log.warn("账号", "登录失败：\(lastError)")
            throw error
        }
    }

    func submitGuardCode(_ code: String) async throws {
        guard !code.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw SteamError.auth(.invalidLoginAuthCode)
        }
        isBusy = true
        defer { isBusy = false }
        try await session.submitGuardCode(code.trimmingCharacters(in: .whitespaces))
    }

    /// Finishes the login: the auth session already authenticated us, so this only
    /// has to perform the CM logon with the token it produced.
    ///
    /// This is the step that kept failing. The token carries a `client` audience, so
    /// the token itself was never the problem; the CM logon sent it with a zero
    /// proto-header steamid, which makes Steam reject the request before it looks at
    /// the credential. `tokenLogon` now sends `individualSteamID`, matching JavaSteam.
    /// Finishes a login by trying every remaining logon shape in one run.
    ///
    /// The auth session already authenticated us, so only the CM logon is in
    /// question. Rather than one hypothesis per build, all four combinations are
    /// attempted here and each EResult is logged:
    ///
    ///   1. token    + Individual header  (what JavaSteam sends)
    ///   2. token    + zero header        (what we always sent before)
    ///   3. password + Individual header
    ///   4. password + zero header
    ///
    /// Whichever succeeds is kept; if none do, the log contains the exact answer.
    func completeLogin(persistent: Bool) async throws {
        let result = try await session.pollAuthorization()
        let name = result.accountName.isEmpty ? pendingAccount : result.accountName
        let token = result.candidates.first(where: { candidate in candidate.field == 3 })?.value
            ?? result.candidates.first?.value
            ?? result.refreshToken
        let password = pendingPasswordCopy
        pendingPasswordCopy = ""

        guard !token.isEmpty || !password.isEmpty else {
            phase = .offline
            throw SteamError.auth(.fail)
        }
        if !token.isEmpty {
            Log.info("账号", "token \(token.count)B → \(SteamJWT.summary(token))")
        }

        var attempts: [(label: String, run: () async throws -> Void)] = []
        let individual = SteamLogon.individualSteamID
        if !token.isEmpty {
            attempts.append(("token+individual", { try await self.session.logonWithTokenShape(token, accountName: name, headerSteamID: individual) }))
            attempts.append(("token+zero", { try await self.session.logonWithTokenShape(token, accountName: name, headerSteamID: 0) }))
        }
        if !password.isEmpty {
            attempts.append(("password+individual", { try await self.session.logonWithPasswordShape(name, password: password, headerSteamID: individual) }))
            attempts.append(("password+zero", { try await self.session.logonWithPasswordShape(name, password: password, headerSteamID: 0) }))
        }

        var failures: [String] = []
        for attempt in attempts {
            do {
                try await attempt.run()
                accountName = name
                phase = .loggedIn
                lastError = ""
                Preferences.lastAccountName = name
                if persistent, !token.isEmpty {
                    KeychainStore.save(token, account: name)
                }
                Log.info("账号", "登录成功（\(attempt.label)）")
                return
            } catch {
                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                failures.append("\(attempt.label)=\(message)")
                Log.warn("账号", "形态 \(attempt.label) 失败：\(message)")
            }
        }

        phase = .offline
        lastError = failures.joined(separator: "；")
        Log.error("账号", "四种形态全部失败：\(lastError)")
        throw SteamError.auth(.invalidPassword)
    }

    private func finishLogin(loginKey: String, account: String, persistent: Bool) async {
        accountName = account
        phase = .loggedIn
        lastError = ""
        Preferences.lastAccountName = account
        if persistent, !loginKey.isEmpty {
            KeychainStore.save(loginKey, account: account)
            Log.info("账号", "login_key 已保存（\(loginKey.count)B）")
        } else if persistent {
            Log.warn("账号", "Steam 没有下发 login_key，下次需要重新登录")
        }
        Log.info("账号", "登录成功：\(account)")
    }

    func cancelLogin() async {
        pendingPasswordCopy = ""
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