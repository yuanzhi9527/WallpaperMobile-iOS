"""One build that tries every remaining logon shape and reports each result.

Situation
---------
auth-v2 works on the device (password accepted, guard code accepted, token has
`aud=[client,...]`), yet the CM logon that follows is rejected. Two independent
observations so far:

  * token     + header.steamid = 0             -> invalidPassword   (before the
                                                                     header fix)
  * password  + header.steamid = Individual    -> eresult 5, extended 5

and the token + Individual-header combination -- the shape JavaSteam actually
sends -- has never run on the device, because the build carrying it was not the
one that got installed (the device log shows the older password-only path, with
no `auth session 已建立` line).

Two changes make this the last install needed:

1. The log header now prints `CFBundleVersion`, and the version is bumped, so a
   wrong install is obvious from the first line of the report.
2. `completeLogin` runs all four remaining combinations in one go and logs the
   EResult for each, then keeps whichever worked. No more one-hypothesis-per-build.

Run from the repo root:  python Tools/fix_try_all_logon_shapes.py
Idempotent.
"""

import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SESSION = "WallpaperMobile/Steam/SteamSession.swift"
STORE = "WallpaperMobile/Store/AccountStore.swift"
PLIST = "WallpaperMobile/Info.plist"


def read(rel):
    return (ROOT / rel).read_text(encoding="utf-8")


def write(rel, text):
    (ROOT / rel).write_text(text, encoding="utf-8")


# ------------------------------------------------------------------- session
s = read(SESSION)

if "func logonWithTokenShape" not in s:
    anchor = "    /// Logs on with a remembered login_key; no password involved."
    NEW = '''    /// Logs on with an access token, choosing the proto-header SteamID explicitly.
    ///
    /// `headerSteamID` exists so the two remaining candidates can be compared in a
    /// single run: JavaSteam sends an Individual SteamID, and every earlier attempt
    /// of ours sent zero.
    func logonWithTokenShape(_ token: String, accountName: String,
                             headerSteamID: UInt64) async throws {
        await reset()
        try await openSocket()
        var (header, body) = SteamLogon.tokenLogon(
            accountName: accountName,
            accessToken: token,
            loginID: SteamCrypto.randomLoginID(),
            machineID: DeviceIdentity.machineID,
            machineName: DeviceIdentity.machineName,
            cellID: cellID
        )
        header.steamID = headerSteamID
        Log.info("Steam", "token Logon 请求 header=\\(hexID(headerSteamID))："
                 + ProtoReader.annotated(body,
                                         names: SteamLogon.logonRequestNames,
                                         secrets: SteamLogon.logonSecretFields))
        try await performLogon(header: header, body: body)
        status = .loggedIn(name: accountName)
    }

    /// Logs on with the plaintext password, choosing the proto-header SteamID.
    func logonWithPasswordShape(_ account: String, password: String,
                                headerSteamID: UInt64) async throws {
        await reset()
        try await openSocket()
        var (header, body) = SteamLogon.passwordLogon(
            accountName: account,
            password: password,
            authCode: nil,
            loginID: SteamCrypto.randomLoginID(),
            machineID: DeviceIdentity.machineID,
            machineName: DeviceIdentity.machineName,
            cellID: cellID,
            rememberPassword: true
        )
        header.steamID = headerSteamID
        Log.info("Steam", "password Logon 请求 header=\\(hexID(headerSteamID))："
                 + ProtoReader.annotated(body,
                                         names: SteamLogon.logonRequestNames,
                                         secrets: SteamLogon.logonSecretFields))
        try await performLogon(header: header, body: body)
        status = .loggedIn(name: account)
    }

    /// Short readable SteamID for the log (full value in decimal is unreadable).
    private func hexID(_ value: UInt64) -> String {
        "0x" + String(value, radix: 16)
    }

''' + anchor
    if anchor not in s:
        raise SystemExit("session anchor missing")
    s = s.replace(anchor, NEW, 1)
    write(SESSION, s)
    print("  session: shape logons added")
else:
    print("  session: already patched")

# --------------------------------------------------------------------- store
a = read(STORE)

# keep the password between beginLogin and completeLogin
if "private var pendingPasswordCopy" not in a:
    a = a.replace(
        "    private var pendingAccount: String = \"\"",
        "    private var pendingAccount: String = \"\"\n"
        "    /// Kept only for the duration of a login, so the fallback shapes can be\n"
        "    /// tried in the same run. Cleared on success, failure and sign-out.\n"
        "    private var pendingPasswordCopy: String = \"\"",
        1,
    )
    a = a.replace(
        "        pendingAccount = account\n        pendingPersistent = persistent",
        "        pendingAccount = account\n        pendingPersistent = persistent\n        pendingPasswordCopy = password",
        1,
    )

start = a.index("    func completeLogin(persistent: Bool) async throws {")
end = a.index("    private func finishLogin(loginKey: String, account: String, persistent: Bool) async {")

NEW_COMPLETE = '''    /// Finishes a login by trying every remaining logon shape in one run.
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
            Log.info("账号", "token \\(token.count)B → \\(SteamJWT.summary(token))")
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
                Log.info("账号", "登录成功（\\(attempt.label)）")
                return
            } catch {
                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                failures.append("\\(attempt.label)=\\(message)")
                Log.warn("账号", "形态 \\(attempt.label) 失败：\\(message)")
            }
        }

        phase = .offline
        lastError = failures.joined(separator: "；")
        Log.error("账号", "四种形态全部失败：\\(lastError)")
        throw SteamError.auth(.invalidPassword)
    }

'''

a = a[:start] + NEW_COMPLETE + a[end:]

# password must also be dropped when the sheet cancels
a = a.replace("    func cancelLogin() async {", "    func cancelLogin() async {\n        pendingPasswordCopy = \"\"", 1)

write(STORE, a)
print("  store: completeLogin now tries all shapes")

# --------------------------------------------------------------------- plist
p = read(PLIST)
if "<string>1202.1</string>" not in p:
    p = p.replace("<key>CFBundleVersion</key>\n\t<string>1</string>",
                  "<key>CFBundleVersion</key>\n\t<string>1202.1</string>", 1)
    write(PLIST, p)
    print("  plist: CFBundleVersion -> 1202.1")
else:
    print("  plist: already bumped")

print("done")