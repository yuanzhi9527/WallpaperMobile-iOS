"""Makes the logon path self-diagnosing instead of reporting ok/fail only.

Why: the last four device logs all ended at

    Authentication.GetPasswordRSAPublicKey#1 ok 530B
    发送密码 Logon 请求
    密码 Logon 被拒绝：invalidPassword

which says nothing about what was actually sent or what Steam actually answered.
`eresult_extended` and `account_flags` were never even read, and the request body
was never inspected, so each attempt only produced a new guess.

This adds:

  * `ProtoReader.annotated` -- a field-by-field dump with real field names, varint
    values, short readable strings, and `(len=N)` for secret fields (password,
    login_key, auth_code, machine_id are never printed).
  * request/response name tables for `CMsgClientLogon` and its response.
  * logging of the annotated request and response on every attempt, success or
    failure, plus `eresult_extended` / `account_flags` explicitly.
  * ONE build that tries both accepted password encodings (plaintext and
    RSA-base64) and reports each result, so a single install answers the question
    that four installs could not.

Run from the repo root:  python Tools/fix_logon_diagnostics.py
Idempotent.
"""

import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
PROTO = "WallpaperMobile/Steam/Proto.swift"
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


# =====================================================================  Proto
p = read(PROTO)

if "static func annotated(" not in p:
    p = replace_once(
        p,
        "    private static func readVarint(",
        '''    /// Field-by-field dump with real names, for diagnosing protocol rejections.
    ///
    /// Varints are printed with their value, short printable strings as their
    /// text, everything else as its byte length. Fields named in `secrets` are
    /// always reduced to `(len=N)` so credentials never reach the log.
    static func annotated(_ data: Data, names: [Int: String] = [:],
                          secrets: Set<Int> = []) -> String {
        var parts: [String] = []
        var index = data.startIndex
        let end = data.endIndex
        while index < end, parts.count < 60 {
            guard let (key, afterKey) = readVarint(data, index) else { break }
            let field = Int(key >> 3)
            let wire = Int(key & 7)
            index = afterKey
            let label = names[field].map { "\\(field):\\($0)" } ?? "\\(field)"
            switch wire {
            case 0:
                guard let (value, next) = readVarint(data, index) else {
                    return parts.joined(separator: " ")
                }
                parts.append("\\(label)=\\(value)")
                index = next
            case 1:
                parts.append("\\(label)=fixed64")
                index += 8
            case 2:
                guard let (len, next) = readVarint(data, index) else {
                    return parts.joined(separator: " ")
                }
                let count = Int(len)
                index = next
                let payload = (index + count <= end) ? data[index..<(index + count)] : nil
                if secrets.contains(field) {
                    parts.append("\\(label)(len=\\(count))")
                } else if count <= 48, let payload,
                          let text = String(data: payload, encoding: .utf8),
                          text.allSatisfy({ byte in
                              guard let scalar = byte.asciiValue else { return false }
                              return scalar >= 32 && scalar < 127
                          }) {
                    parts.append("\\(label)=\\"\\(text)\\"")
                } else {
                    parts.append("\\(label)(len=\\(count))")
                }
                index += count
            case 5:
                parts.append("\\(label)=fixed32")
                index += 4
            default:
                return parts.joined(separator: " ")
            }
            if index > end { break }
        }
        return parts.isEmpty ? "(空)" : parts.joined(separator: " ")
    }

    private static func readVarint(''',
        "annotated",
    )
    write(PROTO, p)
    print("  proto patched")
else:
    print("  proto already patched")


# ==================================================================  Messages
m = read(MESSAGES)

if "logonRequestNames" not in m:
    m = replace_once(
        m,
        "    /// `CMsgClientLogon` with a password, the way the desktop client does it.",
        '''    /// Field names for `CMsgClientLogon`, used by the diagnostic dump.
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

    /// `CMsgClientLogon` with a password, the way the desktop client does it.''',
        "request names",
    )
    write(MESSAGES, m)
    print("  messages patched")
else:
    print("  messages already patched")


# ===================================================================  Session
s = read(SESSION)

start = s.index("    private func performPasswordLogon(authCode: String?, persistent: Bool) async throws -> LoginChallenge? {")
end = s.index("    /// Logs on with a remembered login_key; no password involved.")

NEW = '''    /// Logs on with the user's password.
    ///
    /// Both password encodings that Steam clients use are attempted in one run
    /// (plaintext and RSA-base64), and every request/response is dumped with field
    /// names. This exists because four separate builds produced the same
    /// `invalidPassword` with no evidence about which part was wrong.
    ///
    /// - Returns: nil when the logon succeeded, otherwise the pending challenge.
    private func performPasswordLogon(authCode: String?, persistent: Bool) async throws -> LoginChallenge? {
        guard let pending = pendingPassword else { throw SteamError.auth(.fail) }
        Log.info("账号", "登录账号名：\\(pending.account)（\\(pending.account.count) 字符）")

        // The RSA variant needs a key from Steam; fetch it once.
        var encryptedPassword: String?
        do {
            let keyBody = try await call(SteamAuthMessages.getPasswordRSAPublicKey,
                                         SteamAuthMessages.rsaKeyRequest(accountName: pending.account))
            if let rsa = SteamAuthMessages.parseRSAKey(keyBody),
               let encrypted = SteamCrypto.rsaEncryptPKCS1(plaintext: Data(pending.password.utf8),
                                                           modulusHex: rsa.modulus,
                                                           exponentHex: rsa.exponent) {
                encryptedPassword = SteamCrypto.base64WithoutPadding(encrypted)
                Log.info("Steam", "RSA 公钥就绪 modulus=\\(rsa.modulus.count)字符 timestamp=\\(rsa.timestamp)")
            } else {
                Log.warn("Steam", "RSA 公钥解析或加密失败")
            }
        } catch {
            Log.warn("Steam", "获取 RSA 公钥失败：\\(error.localizedDescription)")
        }

        var variants: [(label: String, value: String)] = [("明文", pending.password)]
        if let encryptedPassword, !encryptedPassword.isEmpty {
            variants.append(("RSA", encryptedPassword))
        }

        var lastResult: EResult = .fail
        var lastReplyBody = Data()

        for variant in variants {
            await reset()
            try await openSocket()
            let (header, body) = SteamLogon.passwordLogon(
                accountName: pending.account,
                password: variant.value,
                authCode: authCode,
                loginID: SteamCrypto.randomLoginID(),
                machineID: DeviceIdentity.machineID,
                machineName: DeviceIdentity.machineName,
                cellID: cellID,
                rememberPassword: persistent
            )
            Log.info("Steam", "密码 Logon 请求[\\(variant.label)]："
                     + ProtoReader.annotated(body,
                                             names: SteamLogon.logonRequestNames,
                                             secrets: SteamLogon.logonSecretFields))
            let reply = try await queueLogon(header: header, body: body)
            lastReplyBody = reply.body
            let result = SteamLogon.parseLogonResponse(reply.body)
            lastResult = result.result
            Log.info("Steam", "密码 Logon 响应[\\(variant.label)]："
                     + ProtoReader.annotated(reply.body, names: SteamLogon.logonResponseNames))
            Log.info("Steam", "解读[\\(variant.label)]：eresult=\\(result.result.rawValue)"
                     + "(\\(result.result.display)) 扩展=\\(extendedResult(reply.body))"
                     + " 账号标记=\\(accountFlags(reply.body))"
                     + " 邮箱域=\\(result.emailDomain.isEmpty ? "无" : result.emailDomain)"
                     + " cell=\\(result.cellID) 心跳=\\(result.heartbeatSeconds)")

            switch result.result {
            case .ok:
                Log.info("Steam", "密码 Logon 成功[\\(variant.label)] steamID=\\(reply.header.steamID)")
                steamID = reply.header.steamID != 0 ? reply.header.steamID : result.steamID
                cellID = result.cellID
                heartbeatSeconds = max(9, result.heartbeatSeconds)
                status = .loggedIn(name: pending.account)
                pendingPassword = nil
                return nil
            case .accountLogonDenied, .invalidLoginAuthCode:
                Log.info("Steam", "需要邮件验证码[\\(variant.label)]（\\(result.emailDomain)）")
                let confirmation = SteamAuthMessages.Confirmation(type: .emailCode,
                                                                  message: result.emailDomain)
                return LoginChallenge(confirmations: [confirmation],
                                      primary: confirmation,
                                      steamID: result.steamID)
            case .accountLoginDeniedNeedTwoFactor, .twoFactorCodeMismatch:
                Log.info("Steam", "需要手机令牌验证码[\\(variant.label)]")
                let confirmation = SteamAuthMessages.Confirmation(type: .deviceCode, message: "")
                return LoginChallenge(confirmations: [confirmation],
                                      primary: confirmation,
                                      steamID: result.steamID)
            default:
                Log.warn("Steam", "该编码被拒绝[\\(variant.label)]：\\(result.result)")
            }
        }

        Log.error("Steam", "两种编码都被拒绝，最后响应："
                  + ProtoReader.annotated(lastReplyBody, names: SteamLogon.logonResponseNames))
        throw SteamError.logon(lastResult)
    }

    /// `eresult_extended` (field 10) — often names the real reason when `eresult`
    /// is the generic `invalidPassword`.
    private func extendedResult(_ body: Data) -> String {
        let r = ProtoReader(body)
        guard let value = r.int32(10) else { return "无" }
        return "\\(value)"
    }

    /// `account_flags` (field 6) — reveals locked/limited/reset-needed states.
    private func accountFlags(_ body: Data) -> String {
        let r = ProtoReader(body)
        guard let value = r.uint(6) else { return "无" }
        return "0x" + String(value, radix: 16)
    }

'''

s = s[:start] + NEW + s[end:]
write(SESSION, s)
print("  session patched")
print("done")
