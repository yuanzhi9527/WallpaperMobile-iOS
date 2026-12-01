"""Fixes the classic password logon using evidence from a local CM probe.

Device log (2026-12-01 15:41, the build with field dumps):

    密码 Logon 请求[明文]：... 50:account_name="yuanzhi592" 51:password(len=11) ...
    密码 Logon 响应[明文]：1:eresult=5 24=0 25=0
    密码 Logon 请求[RSA] ：... 51:password(len=342) ...
    密码 Logon 响应[RSA] ：1:eresult=5 24=0 25=0

Note what is *absent* from that response: `eresult_extended` (field 10). The local
probe `Tools/probe/probe_header_steamid.py` pins down what that means:

    H1 header.steamid=0            no password  -> eresult=5
    H2 header.steamid=individual    no password  -> eresult=5 eresult_extended=5
    H5 header.steamid=anon         (control)     -> eresult=1 OK

A zero header steamid gets the generic rejection with no extended code, exactly
what the device showed. With the individual SteamID in the header, Steam answers
`eresult_extended`, i.e. it actually evaluates the credentials.

SteamKit2's `SteamUser.LogOn` -- the reference implementation JavaSteam ports, and
JavaSteam is what the Android original uses -- sends:

    logon.ProtoHeader.steamid = new SteamID(AccountID, DesktopInstance,
                                            Universe.Public, Individual).ToUInt64();
    logon.Body.password = details.Password;     // plaintext, not RSA

So two things were wrong here: the header steamid was 0, and the password was
being RSA-encrypted for a field that wants plaintext.

Run from the repo root:  python Tools/fix_header_steamid.py
Idempotent.
"""

import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
MESSAGES = "WallpaperMobile/Steam/SteamMessages.swift"
SESSION = "WallpaperMobile/Steam/SteamSession.swift"


def read(rel):
    return (ROOT / rel).read_text(encoding="utf-8")


def write(rel, text):
    (ROOT / rel).write_text(text, encoding="utf-8")


def replace_once(text, old, new, label):
    if old not in text:
        raise SystemExit("anchor missing (%s):\n%s" % (label, old[:240]))
    return text.replace(old, new, 1)


# ------------------------------------------------------------------ constants
m = read(MESSAGES)

if "individualSteamID" not in m:
    m = replace_once(
        m,
        "    /// Anonymous SteamID: universe public (1), account type anon user (10).\n"
        "    static let anonymousSteamID: UInt64 = (1 << 56) | (10 << 52)",
        "    /// Anonymous SteamID: universe public (1), account type anon user (10).\n"
        "    static let anonymousSteamID: UInt64 = (1 << 56) | (10 << 52)\n"
        "    /// Individual account, public universe, desktop instance:\n"
        "    /// `new SteamID(0, 1, Universe.Public, EAccountType.Individual)`.\n"
        "    ///\n"
        "    /// `CMsgClientLogon` must carry this in the proto header for Steam to\n"
        "    /// treat the message as a credential logon. With a zero steamid it answers\n"
        "    /// the generic `invalidPassword` *without* `eresult_extended`, which is\n"
        "    /// exactly the response that kept this login failing.\n"
        "    static let individualSteamID: UInt64 = (1 << 56) | (1 << 52) | (1 << 32)",
        "individualSteamID",
    )
    write(MESSAGES, m)
    print("  constant added")
else:
    print("  constant present")

# ------------------------------------------------------------------- builders
m = read(MESSAGES)

if "header.steamID = 0" in m:
    # Both credential logon builders must set the individual steamid.
    m = m.replace(
        '''    static func passwordLogon(accountName: String, password: String, authCode: String?,
                              loginID: UInt32, machineID: Data, machineName: String,
                              cellID: UInt32, rememberPassword: Bool) -> (header: SteamHeader, body: Data) {
        var header = SteamHeader()
        header.steamID = 0''',
        '''    static func passwordLogon(accountName: String, password: String, authCode: String?,
                              loginID: UInt32, machineID: Data, machineName: String,
                              cellID: UInt32, rememberPassword: Bool) -> (header: SteamHeader, body: Data) {
        var header = SteamHeader()
        // Not zero: a zero steamid makes Steam reject the logon without ever
        // evaluating the credentials.
        header.steamID = individualSteamID''',
    )
    m = m.replace(
        '''    static func loginKeyLogon(accountName: String, loginKey: String, loginID: UInt32,
                              machineID: Data, machineName: String,
                              cellID: UInt32) -> (header: SteamHeader, body: Data) {
        var header = SteamHeader()
        header.steamID = 0''',
        '''    static func loginKeyLogon(accountName: String, loginKey: String, loginID: UInt32,
                              machineID: Data, machineName: String,
                              cellID: UInt32) -> (header: SteamHeader, body: Data) {
        var header = SteamHeader()
        header.steamID = individualSteamID''',
    )
    # The token logon has the same requirement when it is used.
    m = m.replace(
        '''    static func tokenLogon(accountName: String, accessToken: String, loginID: UInt32,
                           machineID: Data, machineName: String, cellID: UInt32,
                           includeAccountName: Bool = true,
                           tokenField: Int = 108,
                           clientInstanceID: UInt64? = nil) -> (header: SteamHeader, body: Data) {
        var header = SteamHeader()
        header.steamID = 0''',
        '''    static func tokenLogon(accountName: String, accessToken: String, loginID: UInt32,
                           machineID: Data, machineName: String, cellID: UInt32,
                           includeAccountName: Bool = true,
                           tokenField: Int = 108,
                           clientInstanceID: UInt64? = nil) -> (header: SteamHeader, body: Data) {
        var header = SteamHeader()
        header.steamID = individualSteamID''',
    )
    write(MESSAGES, m)
    print("  builders now set individualSteamID")
else:
    print("  builders already fixed")

# -------------------------------------------------------------------- session
s = read(SESSION)

# Drop the RSA variant: field 51 wants plaintext (SteamKit2 sends plaintext).
if "两种编码都被拒绝" in s:
    start = s.index("    private func performPasswordLogon(authCode: String?, persistent: Bool) async throws -> LoginChallenge? {")
    end = s.index("    /// Logs on with a remembered login_key; no password involved.")

    NEW = '''    /// Logs on with the user's password.
    ///
    /// Field 51 carries the password as plaintext; SteamKit2 (and JavaSteam, which
    /// the Android original uses) send it that way. RSA encryption belongs to the
    /// auth-v2 `encrypted_password`, not to this message.
    ///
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
        Log.info("Steam", "密码 Logon 请求："
                 + ProtoReader.annotated(body,
                                         names: SteamLogon.logonRequestNames,
                                         secrets: SteamLogon.logonSecretFields))
        let reply = try await queueLogon(header: header, body: body)
        let result = SteamLogon.parseLogonResponse(reply.body)
        Log.info("Steam", "密码 Logon 响应："
                 + ProtoReader.annotated(reply.body, names: SteamLogon.logonResponseNames))
        Log.info("Steam", "解读：eresult=\\(result.result.rawValue)(\\(result.result.display))"
                 + " 扩展=\\(extendedResult(reply.body)) 账号标记=\\(accountFlags(reply.body))"
                 + " 邮箱域=\\(result.emailDomain.isEmpty ? "无" : result.emailDomain)"
                 + " cell=\\(result.cellID) 心跳=\\(result.heartbeatSeconds)")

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

'''
    s = s[:start] + NEW + s[end:]
    write(SESSION, s)
    print("  performPasswordLogon simplified to plaintext")
else:
    print("  performPasswordLogon already single-variant")

print("done")
