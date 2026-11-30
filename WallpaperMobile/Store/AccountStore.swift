import Foundation
import Observation

/// Owns the Steam connection and the stored refresh token.
///
/// Session policy (matches Android):
///   * browsing/discovery works anonymously ("公开浏览"),
///   * downloading and online playback require a real logon,
///   * the refresh token lives in the Keychain, never in UserDefaults.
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

    // MARK: Session restore

    /// Called once at launch: if a token exists, silently restore the session.
    func restore() async {
        guard phase == .offline else { return }
        let account = Preferences.lastAccountName
        guard !account.isEmpty, let token = KeychainStore.read(account: account) else { return }
        isRestoring = true
        defer { isRestoring = false }
        await connect(using: token, account: account, silent: true)
    }

    private func connect(using token: String, account: String, silent: Bool) async {
        phase = .connecting
        do {
            try await session.logon(token: token, accountName: account)
            accountName = account
            phase = .loggedIn
            lastError = ""
        } catch {
            phase = .offline
            lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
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

    /// Waits for the auth session to produce a refresh token, then logs on.
    func completeLogin(persistent: Bool) async throws {
        let result = try await session.pollAuthorization()
        if persistent {
            KeychainStore.save(result.refreshToken, account: result.accountName)
        }
        Preferences.lastAccountName = result.accountName
        accountName = result.accountName
        phase = .loggedIn
        lastError = ""
        // The auth session already authenticated us; make sure the CM is in a
        // logged-on state for content calls.
        try? await session.logon(token: result.refreshToken, accountName: result.accountName)
    }

    func cancelLogin() async {
        await session.cancelAuthorization()
        phase = canBrowse ? .anonymous : .offline
    }

    // MARK: Sign out

    func signOut() async {
        let account = accountName.isEmpty ? Preferences.lastAccountName : accountName
        if !account.isEmpty {
            KeychainStore.delete(account: account)
        }
        Preferences.lastAccountName = ""
        accountName = ""
        await session.disconnect()
        phase = .offline
    }
}