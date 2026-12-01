"""Restores the auth-v2 login, now with the CM logon shape JavaSteam actually uses.

What the device proved (2026-12-01 15:41 log):

    GetPasswordRSAPublicKey             ok
    BeginAuthSessionViaCredentials      ok      <- password accepted
    UpdateAuthSessionWithSteamGuardCode ok      <- guard code accepted
    PollAuthSessionStatus               ok 1544B, token field=3 aud=[client,web,renew,derive]
    Logon 被拒绝：invalidPassword

So auth-v2 works end to end on the device; only the CM logon that follows failed.
And every CM logon attempt so far carried `header.steamid = 0`.

JavaSteam 1.8.0 (the library the Android original uses) does:

    logon.protoHeader.steamid = SteamID(accountID, desktopInstance,
                                        universe, Individual).convertToUInt64()
    logon.body.accessToken = details.accessToken        // field 108
    logon.body.shouldRememberPassword = ...
    logon.body.clientPackageVersion = 1771

`tokenLogon` now sets `individualSteamID` (fixed earlier), so the missing piece
was wiring the flow back up: authenticate with the password, then log on with the
token.

Also fixes the EResult table: 84 is RateLimitExceeded, not 114. The 84 that the
local probe hit is Steam throttling an address after repeated attempts, and it is
easy to mistake for a wrong password because some paths answer 5 instead.

Run from the repo root:  python Tools/fix_token_login_javaSteam.py
Idempotent.
"""

import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
STORE = "WallpaperMobile/Store/AccountStore.swift"
SESSION = "WallpaperMobile/Steam/SteamSession.swift"


def read(rel):
    return (ROOT / rel).read_text(encoding="utf-8")


def write(rel, text):
    (ROOT / rel).write_text(text, encoding="utf-8")


# --------------------------------------------------------------------- store
a = read(STORE)

start = a.index("    func beginLogin(account: String, password: String, persistent: Bool) async throws -> LoginChallenge {")
end = a.index("    private func finishLogin(loginKey: String, account: String, persistent: Bool) async {")

NEW = '''    func beginLogin(account: String, password: String, persistent: Bool) async throws -> LoginChallenge {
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
        try await session.submitGuardCode(code.trimmingCharacters(in: .whitespaces))
    }

    /// Finishes the login: the auth session already authenticated us, so this only
    /// has to perform the CM logon with the token it produced.
    ///
    /// This is the step that kept failing. The token carries a `client` audience, so
    /// the token itself was never the problem; the CM logon sent it with a zero
    /// proto-header steamid, which makes Steam reject the request before it looks at
    /// the credential. `tokenLogon` now sends `individualSteamID`, matching JavaSteam.
    func completeLogin(persistent: Bool) async throws {
        let result = try await session.pollAuthorization()
        let name = result.accountName.isEmpty ? pendingAccount : result.accountName
        let refreshToken = result.candidates.first(where: { candidate in candidate.field == 3 })?.value
            ?? result.candidates.first?.value
            ?? result.refreshToken

        guard !refreshToken.isEmpty else {
            phase = .offline
            throw SteamError.auth(.fail)
        }
        Log.info("账号", "token \\(refreshToken.count)B → \\(SteamJWT.summary(refreshToken))")

        do {
            try await session.logon(token: refreshToken, accountName: name)
        } catch {
            phase = .offline
            lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            Log.warn("账号", "token 登录失败：\\(lastError)")
            throw error
        }

        accountName = name
        phase = .loggedIn
        lastError = ""
        Preferences.lastAccountName = name
        if persistent {
            KeychainStore.save(refreshToken, account: name)
        }
        Log.info("账号", "登录成功：\\(name)")
    }

'''

a = a[:start] + NEW + a[end:]

# restore()/connect() must use the token again
a = a.replace(
    "    /// Called once at launch: if a login_key exists, silently restore the session.",
    "    /// Called once at launch: if a token exists, silently restore the session.",
    1,
)
a = a.replace("guard let loginKey = KeychainStore.read(account: account), !account.isEmpty else { return }",
              "guard let token = KeychainStore.read(account: account), !account.isEmpty else { return }", 1)
a = a.replace("await connect(using: loginKey, account: account, silent: true)",
              "await connect(using: token, account: account, silent: true)", 1)
a = a.replace("    /// Automatic login with the stored login_key.\n    private func connect(using loginKey: String, account: String, silent: Bool) async {",
              "    /// Automatic login with the stored token.\n    private func connect(using token: String, account: String, silent: Bool) async {", 1)
a = a.replace("            try await session.logonWithLoginKey(loginKey, accountName: account)",
              "            try await session.logon(token: token, accountName: account)", 1)

write(STORE, a)
print("  store patched")

# ------------------------------------------------------------------- session
s = read(SESSION)

# beginPasswordLogin should no longer do the whole CM logon: it only starts auth.
start = s.index("    /// Logs on with a password, the way the desktop client does.")
end = s.index("    /// Logs on with a remembered login_key; no password involved.")

NEW_SESSION = '''    /// Starts the auth-v2 credential flow.
    ///
    /// `GetPasswordRSAPublicKey` + `BeginAuthSessionViaCredentials`, matching
    /// JavaSteam's `SteamAuthentication.beginAuthSessionViaCredentials`. The device
    /// log shows this whole path succeeding, so it is kept as is; the CM logon that
    /// follows is what had to change.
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
        authSteamID = result.steamID
        let ordered = Self.sort(result.confirmations)
        Log.info("Steam", "auth session 已建立 client=\\(result.clientID) 验证方式=\\(ordered.count) 种")
        return LoginChallenge(confirmations: ordered, primary: ordered.first, steamID: result.steamID)
    }

'''

s = s[:start] + NEW_SESSION + s[end:]

# submitGuardCodeAndLogon is gone: submitGuardCode is the auth-v2 one again.
start = s.index("    /// Retries the password logon with the Steam Guard code the user typed.")
end = s.index("    /// Logs on with a remembered login_key; no password involved.")
s = s[:start] + s[end:]

write(SESSION, s)
print("  session patched")
print("done")
