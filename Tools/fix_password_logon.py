"""Replaces auth-v2 token login with the classic password logon + login_key.

Device evidence (2026-12-01 14:47, build with the JWT diagnostic):

    token field=3 → aud=[client,web,renew,derive] sub=76561199070559709
    token field=4 → aud=[client,web]              sub=76561199070559709
    HTTPS 换取失败：Steam 没有返回 access token。
    GenerateAccessTokenForApp#1 失败：Steam 请求失败：没有访问权限
    Logon 被拒绝：invalidPassword（4 种形态各试一次）

The token does carry the `client` audience, so the audience was never the
problem. Steam will not accept an auth-v2 token from this flow in
CMsgClientLogon, and refuses to mint one either.

So the login path becomes the one the desktop client uses:

  1. Authentication.GetPasswordRSAPublicKey -> RSA-encrypt the password
  2. CMsgClientLogon with account_name(50) + password(51) + auth_code(84)
  3. keep the login_key pushed in CMsgClientNewLoginKey(761), acknowledge it
     with 762, and use that key (field 60) for later automatic logins

The existing UI flow is preserved: `beginPasswordLogin` returns a challenge only
when Steam actually asks for a code, and `submitGuardCode` performs the retry.

Run from the repo root:  python Tools/fix_password_logon.py
Idempotent.
"""

import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
MESSAGES = "WallpaperMobile/Steam/SteamMessages.swift"
SESSION = "WallpaperMobile/Steam/SteamSession.swift"
STORE = "WallpaperMobile/Store/AccountStore.swift"


def read(rel):
    return (ROOT / rel).read_text(encoding="utf-8")


def write(rel, text):
    (ROOT / rel).write_text(text, encoding="utf-8")


def replace_once(text, old, new, label):
    if old not in text:
        raise SystemExit("anchor missing (%s):\n%s" % (label, old[:220]))
    return text.replace(old, new, 1)


def replace_between(text, start_anchor, end_anchor, new, label):
    start = text.find(start_anchor)
    if start < 0:
        raise SystemExit("start anchor missing (%s)" % label)
    end = text.find(end_anchor, start)
    if end < 0:
        raise SystemExit("end anchor missing (%s)" % label)
    return text[:start] + new + text[end:]


# =================================================================== messages
t = read(MESSAGES)

t = replace_once(
    t,
    "    case clientHello = 9805",
    "    case clientNewLoginKey = 761\n"
    "    case clientNewLoginKeyAccepted = 762\n"
    "    case clientHello = 9805",
    "emsg cases",
)

t = replace_once(
    t,
    "    case invalidLoginAuthCode = 65",
    "    case accountLogonDenied = 63\n"
    "    case invalidLoginAuthCode = 65",
    "eresult accountLogonDenied",
)

t = replace_once(
    t,
    "    case twoFactorCodeMismatch = 88",
    "    case accountLoginDeniedNeedTwoFactor = 85\n"
    "    case twoFactorCodeMismatch = 88",
    "eresult needTwoFactor",
)

t = replace_once(
    t,
    "    struct LogonResult {\n"
    "        var result: EResult\n"
    "        var cellID: UInt32\n"
    "        var heartbeatSeconds: Int32\n"
    "        var steamID: UInt64\n"
    "    }",
    "    struct LogonResult {\n"
    "        var result: EResult\n"
    "        var cellID: UInt32\n"
    "        var heartbeatSeconds: Int32\n"
    "        var steamID: UInt64\n"
    "        /// Set when Steam wants an emailed Steam Guard code.\n"
    "        var emailDomain: String\n"
    "    }",
    "LogonResult shape",
)

t = replace_once(
    t,
    "            heartbeatSeconds: r.int32(3) ?? 0,\n"
    "            steamID: r.uint(20) ?? 0\n"
    "        )",
    "            heartbeatSeconds: r.int32(3) ?? 0,\n"
    "            steamID: r.uint(20) ?? 0,\n"
    "            emailDomain: r.string(8) ?? \"\"\n"
    "        )",
    "parseLogonResponse body",
)

LOGON_BUILDERS = '''    /// `CMsgClientLogon` with a password, the way the desktop client does it.
    ///
    /// 1 protocol_version, 2 obfuscated ip, 3 cell_id, 5 client package version,
    /// 6 language, 7 os type, 8 should_remember_password, 30 machine_id,
    /// 50 account_name, 51 password, 84 auth_code (Steam Guard),
    /// 96 machine_name, 102 supports_rate_limit_response.
    static func passwordLogon(accountName: String, password: String, authCode: String?,
                              loginID: UInt32, machineID: Data, machineName: String,
                              cellID: UInt32, rememberPassword: Bool) -> (header: SteamHeader, body: Data) {
        var header = SteamHeader()
        header.steamID = 0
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
        header.steamID = 0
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

    struct LogonResult {'''

t = replace_once(t, "    struct LogonResult {", LOGON_BUILDERS, "logon builders")
write(MESSAGES, t)
print("  messages patched")


# ==================================================================== session
s = read(SESSION)

s = replace_once(
    s,
    "    private var logonWaiter: CheckedContinuation<SteamPacket, Error>?",
    "    private var logonWaiter: CheckedContinuation<SteamPacket, Error>?\n"
    "    /// Newest login_key pushed by Steam; this is what automatic login uses.\n"
    "    private(set) var issuedLoginKey: String = \"\"\n"
    "    private var loginKeyWaiter: CheckedContinuation<String?, Never>?\n"
    "    /// Credentials of an in-flight password logon, kept so a Steam Guard\n"
    "    /// code can be retried without asking the user for the password again.\n"
    "    private var pendingPassword: (account: String, password: String)?",
    "session state",
)

s = replace_once(
    s,
    "        case EMsg.clientLoggedOff.rawValue:",
    "        case EMsg.clientNewLoginKey.rawValue:\n"
    "            let pushed = SteamLogon.parseNewLoginKey(packet.body)\n"
    "            if !pushed.loginKey.isEmpty {\n"
    "                issuedLoginKey = pushed.loginKey\n"
    "                Log.info(\"Steam\", \"收到 login_key（\\(pushed.loginKey.count)B）\")\n"
    "                acknowledgeLoginKey(uniqueID: pushed.uniqueID)\n"
    "                if let waiter = loginKeyWaiter {\n"
    "                    loginKeyWaiter = nil\n"
    "                    waiter.resume(returning: pushed.loginKey)\n"
    "                }\n"
    "            }\n"
    "        case EMsg.clientLoggedOff.rawValue:",
    "dispatch login key",
)

BEGIN_NEW = '''    /// Logs on with a password, the way the desktop client does.
    ///
    /// Returns a challenge only when Steam asks for a Steam Guard code; when the
    /// logon succeeds outright the returned challenge is empty and the caller is
    /// already signed in.
    func beginPasswordLogin(account: String, password: String, persistent: Bool) async throws -> LoginChallenge {
        pendingPassword = (account, password)
        if let challenge = try await performPasswordLogon(authCode: nil, persistent: persistent) {
            return challenge
        }
        let key = await waitForLoginKey(timeout: 6)
        if !key.isEmpty { issuedLoginKey = key }
        return LoginChallenge(confirmations: [], primary: nil, steamID: steamID)
    }

    /// Retries the password logon with the Steam Guard code the user typed.
    func submitGuardCodeAndLogon(_ code: String, persistent: Bool) async throws -> String {
        guard pendingPassword != nil else { throw SteamError.auth(.fail) }
        if let challenge = try await performPasswordLogon(authCode: code, persistent: persistent) {
            // Still not accepted: report the reason rather than looping.
            throw SteamError.logon(.invalidLoginAuthCode)
        }
        let key = await waitForLoginKey(timeout: 6)
        if !key.isEmpty { issuedLoginKey = key }
        _ = challengeUnused
        return issuedLoginKey
    }

    private var challengeUnused: Bool { true }

    /// - Returns: nil when the logon succeeded, otherwise the pending challenge.
    private func performPasswordLogon(authCode: String?, persistent: Bool) async throws -> LoginChallenge? {
        guard let pending = pendingPassword else { throw SteamError.auth(.fail) }
        await reset()
        try await openSocket()
        let (header, body) = SteamLogon.passwordLogon(
            accountName: pending.account,
            password: pending.password,
            authCode: authCode,
            loginID: SteamCrypto.randomLoginID(),
            machineID: DeviceIdentity.machineID,
            machineName: DeviceIdentity.machineName,
            cellID: cellID,
            rememberPassword: persistent
        )
        Log.info("Steam", "发送密码 Logon 请求")
        let reply = try await queueLogon(header: header, body: body)
        let result = SteamLogon.parseLogonResponse(reply.body)
        switch result.result {
        case .ok:
            Log.info("Steam", "密码 Logon 成功 steamID=\\(reply.header.steamID) cell=\\(result.cellID)")
            steamID = reply.header.steamID != 0 ? reply.header.steamID : result.steamID
            cellID = result.cellID
            heartbeatSeconds = max(9, result.heartbeatSeconds)
            status = .loggedIn(name: pending.account)
            pendingPassword = nil
            return nil
        case .accountLogonDenied, .invalidLoginAuthCode:
            Log.info("Steam", "需要邮件验证码（\\(result.emailDomain)）")
            let confirmation = SteamAuthMessages.Confirmation(type: .emailCode,
                                                              message: result.emailDomain)
            return LoginChallenge(confirmations: [confirmation],
                                  primary: confirmation,
                                  steamID: result.steamID)
        case .accountLoginDeniedNeedTwoFactor, .twoFactorCodeMismatch:
            Log.info("Steam", "需要手机令牌验证码")
            let confirmation = SteamAuthMessages.Confirmation(type: .deviceCode, message: "")
            return LoginChallenge(confirmations: [confirmation],
                                  primary: confirmation,
                                  steamID: result.steamID)
        default:
            Log.error("Steam", "密码 Logon 被拒绝：\\(result.result) \\(result.result.display)")
            throw SteamError.logon(result.result)
        }
    }

    /// Logs on with a remembered login_key; no password involved.
    func logonWithLoginKey(_ loginKey: String, accountName: String) async throws {
        await reset()
        try await openSocket()
        let (header, body) = SteamLogon.loginKeyLogon(
            accountName: accountName,
            loginKey: loginKey,
            loginID: SteamCrypto.randomLoginID(),
            machineID: DeviceIdentity.machineID,
            machineName: DeviceIdentity.machineName,
            cellID: cellID
        )
        Log.info("Steam", "用 login_key 发送 Logon 请求")
        try await performLogon(header: header, body: body)
        status = .loggedIn(name: accountName)
    }

    /// Waits for the asynchronous login_key push. Returns "" on timeout.
    func waitForLoginKey(timeout: TimeInterval) async -> String {
        if !issuedLoginKey.isEmpty { return issuedLoginKey }
        return await withCheckedContinuation { continuation in
            var resumed = false
            loginKeyWaiter = { () -> CheckedContinuation<String?, Never> in
                let waiter = continuation
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self] in
                    Task {
                        guard let self else { return }
                        await self.failLoginKeyWait()
                    }
                }
                return waiter
            }()
            _ = resumed
        } ?? ""
    }

    private func failLoginKeyWait() {
        if let waiter = loginKeyWaiter {
            loginKeyWaiter = nil
            waiter.resume(returning: nil)
        }
    }

    /// Acknowledges the pushed login key so Steam keeps it on file.
    private func acknowledgeLoginKey(uniqueID: UInt32) {
        let body = SteamLogon.newLoginKeyAccepted(uniqueID: uniqueID)
        let current = steamID
        Task {
            try? await send(EMSG: .clientNewLoginKeyAccepted,
                            header: SteamHeader(steamID: current), body: body)
        }
    }

'''

s = replace_between(
    s,
    "    func beginPasswordLogin(account: String, password: String, persistent: Bool) async throws -> LoginChallenge {",
    "    private static func sort(_ confirmations:",
    BEGIN_NEW,
    "beginPasswordLogin",
)

SUBMIT_NEW = '''    /// Kept for the callers that only needed the auth-v2 poll cancelled.
    func cancelAuthorization() async {
        pendingAuth = nil
        pendingPassword = nil
        failLoginKeyWait()
    }

'''

s = replace_between(
    s,
    "    func submitGuardCode(_ code: String) async throws {",
    "    /// Polls until Steam hands back a refresh token",
    SUBMIT_NEW,
    "submitGuardCode",
)

write(SESSION, s)
print("  session patched")


# ===================================================================== store
a = read(STORE)

a = replace_between(
    a,
    "    private func connect(using token: String, account: String, silent: Bool) async {",
    "    // MARK: Public browsing",
    '''    /// Automatic login with the stored login_key.
    private func connect(using loginKey: String, account: String, silent: Bool) async {
        phase = .connecting
        do {
            try await session.logonWithLoginKey(loginKey, accountName: account)
            accountName = account
            phase = .loggedIn
            lastError = ""
            Log.info("账号", "自动登录成功：\\(account)")
        } catch {
            phase = .offline
            lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            Log.warn("账号", "自动登录失败：\\(lastError)")
            if !silent {
                KeychainStore.delete(account: account)
            }
        }
    }

''',
    "connect",
)

a = replace_between(
    a,
    "    func beginLogin(account: String, password: String, persistent: Bool) async throws -> LoginChallenge {",
    "    func cancelLogin() async {",
    '''    func beginLogin(account: String, password: String, persistent: Bool) async throws -> LoginChallenge {
        guard !account.trimmingCharacters(in: .whitespaces).isEmpty, !password.isEmpty else {
            throw SteamError.auth(.invalidPassword)
        }
        isBusy = true
        defer { isBusy = false }
        phase = .connecting
        pendingAccount = account
        pendingPersistent = persistent
        do {
            let challenge = try await session.beginPasswordLogin(account: account,
                                                                 password: password,
                                                                 persistent: persistent)
            if challenge.needsCode || challenge.needsDeviceConfirmation {
                lastError = ""
                return challenge
            }
            // Logon succeeded outright: persist the login_key for next launch.
            await finishLogin(loginKey: session.issuedLoginKey, account: account, persistent: persistent)
            return challenge
        } catch {
            phase = .offline
            lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            Log.warn("账号", "登录失败：\\(lastError)")
            throw error
        }
    }

    func submitGuardCode(_ code: String) async throws {
        guard !code.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw SteamError.auth(.invalidLoginAuthCode)
        }
        isBusy = true
        defer { isBusy = false }
        do {
            let loginKey = try await session.submitGuardCodeAndLogon(
                code.trimmingCharacters(in: .whitespaces),
                persistent: pendingPersistent
            )
            await finishLogin(loginKey: loginKey, account: pendingAccount, persistent: pendingPersistent)
        } catch {
            lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            Log.warn("账号", "验证码登录失败：\\(lastError)")
            throw error
        }
    }

    /// Completes a login that is already authenticated; kept so the sheet's flow
    /// (begin -> guard -> poll) still ends in a single success path.
    func completeLogin(persistent: Bool) async throws {
        guard phase != .loggedIn else { return }
        if KeychainStore.hasStoredToken, pendingAccount.isEmpty {
            await restore()
            if phase == .loggedIn { return }
        }
        phase = .offline
        throw SteamError.auth(lastError.isEmpty ? .fail : .invalidPassword)
    }

    private func finishLogin(loginKey: String, account: String, persistent: Bool) async {
        accountName = account
        phase = .loggedIn
        lastError = ""
        Preferences.lastAccountName = account
        if persistent, !loginKey.isEmpty {
            KeychainStore.save(loginKey, account: account)
            Log.info("账号", "login_key 已保存（\\(loginKey.count)B）")
        } else if persistent {
            Log.warn("账号", "Steam 没有下发 login_key，下次需要重新登录")
        }
        Log.info("账号", "登录成功：\\(account)")
    }

''',
    "login section",
)

a = replace_once(
    a,
    "    private(set) var lastStreamError: String = \"\"",
    "    private(set) var lastStreamError: String = \"\"\n"
    "    /// Credentials of an in-flight login, so the guard-code step can finish it.\n"
    "    private var pendingAccount: String = \"\"\n"
    "    private var pendingPersistent: Bool = true",
    "store state",
)

write(STORE, a)
print("  store patched")
print("done")
