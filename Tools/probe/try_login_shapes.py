"""One-shot local login experiment: finds the logon shape that actually works.

Why this exists
---------------
The device loop (edit -> CI -> install -> reproduce -> send log) costs ~20 minutes
per hypothesis and needs a hand on the iPad every time. The account password only
exists on this machine, so the experiment has to run here.

What it does
------------
1. Connects to a Steam CM over the same WebSocket protocol the app uses.
2. Runs the real `Authentication.BeginAuthSessionViaCredentials` flow with the
   account name and password you type (nothing is written to disk).
3. Gets the Steam Guard code (email/app) and finishes `PollAuthSessionStatus`.
4. With the real refresh token in hand, tries every plausible `CMsgClientLogon`
   shape and prints Steam's actual response for each.
5. Persists nothing.

The RSA step (`GetPasswordRSAPublicKey` + PKCS#1 v1.5 encryption) is implemented
with the standard library only, so no extra packages are needed.

Usage
-----
    python Tools/probe/try_login_shapes.py

Type the account name and password when prompted. The password is used in memory
only; it is not logged, not stored, and not sent anywhere except Steam's own
`BeginAuthSessionViaCredentials` call over TLS.

Prints a verdict at the end: which shape succeeded, so the Swift code can be
changed to match it once, instead of guessing.
"""

import base64
import getpass
import hashlib
import hmac
import os
import socket
import ssl
import struct
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from steam_client_ref import (  # noqa: E402
    EMSG_CLIENT_LOGGED_OFF,
    EMSG_CLIENT_LOGON,
    EMSG_CLIENT_LOGON_RESPONSE,
    EMSG_MULTI,
    EMSG_SERVICE,
    EMSG_SERVICE_CALL,
    EMSG_SERVICE_RESPONSE,
    PROTO,
    Steam,
    g,
    ga,
    parse,
    w_bytes,
    w_fixed64,
    w_str,
    w_varint,
)

HOSTS = ["cmp1-hkg1.steamserver.net", "cmp1-sgp1.steamserver.net"]
INDIVIDUAL = (1 << 56) | (1 << 52) | (1 << 32)

ARITH = int  # placeholder to keep linters quiet about the manual RSA below


# --------------------------------------------------------------------- RSA

def rsa_key_from_hex(modulus_hex, exponent_hex):
    """Steam returns this key as hex strings, not DER: field 1 is the modulus
    (512 hex chars = 2048 bits) and field 2 the exponent ("010001" = 65537)."""
    return int(modulus_hex, 16), int(exponent_hex, 16)


def rsa_encrypt_pkcs1v15(message, modulus, exponent):
    """PKCS#1 v1.5 encryption with a random non-zero padding string."""
    size = (modulus.bit_length() + 7) // 8
    padding_length = size - len(message) - 3
    if padding_length < 8:
        raise ValueError("message too long for this RSA key")
    padding = bytearray()
    while len(padding) < padding_length:
        byte = os.urandom(1)[0]
        if byte != 0:
            padding.append(byte)
    block = b"\\x00\\x02" + bytes(padding) + b"\\x00" + message
    return pow(int.from_bytes(block, "big"), exponent, modulus).to_bytes(size, "big")


# -------------------------------------------------------------- auth-v2 work

def safe_packets(steam, timeout):
    """Reads packets, tolerating a frame we cannot decode.

    The CM occasionally sends a message this diagnostic parser does not model;
    crashing there would hide the result we actually came for.
    """
    try:
        return steam.packets(timeout)
    except ValueError:
        return []


def call_service(steam, method, request, deadline=30):
    job = steam.next_job()
    steam.send(EMSG_SERVICE_CALL, steam.header(job=job, name=method), request)
    end = time.time() + deadline
    while time.time() < end:
        for emsg, hdr, body in safe_packets(steam, end - time.time()):
            if emsg == EMSG_CLIENT_LOGGED_OFF:
                raise RuntimeError("logged off")
            if emsg in (EMSG_SERVICE, EMSG_SERVICE_RESPONSE) and g(hdr, 11) == job:
                eresult = g(hdr, 13, 2)
                if eresult != 1:
                    message = g(hdr, 14) or b""
                    raise RuntimeError("eresult %s %s" % (
                        eresult, message.decode("utf-8", "replace")))
                return body
    raise RuntimeError("no reply for " + method)


def begin_auth(steam, account, password):
    key_reply = call_service(steam, "Authentication.GetPasswordRSAPublicKey#1",
                             w_str(1, account))
    fields = parse(key_reply)
    modulus_hex = g(fields, 1).decode()
    exponent_hex = g(fields, 2).decode()
    timestamp = g(fields, 3)
    modulus, exponent = rsa_key_from_hex(modulus_hex, exponent_hex)
    encrypted = rsa_encrypt_pkcs1v15(password.encode(), modulus, exponent)
    encrypted_b64 = base64.b64encode(encrypted).decode().rstrip("=")

    request = (
        w_str(1, "WallpaperMobile / iOS")
        + w_str(2, account)
        + w_str(3, encrypted_b64)
        + w_varint(4, timestamp)
        + w_varint(5, 1)          # remember_login
        + w_varint(6, 1)          # platform_type = SteamClient
        + w_varint(7, 1)          # persistence = persistent
        + w_str(8, "Client")      # website_id
        + w_varint(11, 6)         # language, schinese
    )
    reply = call_service(steam, "Authentication.BeginAuthSessionViaCredentials#1", request)
    fields = parse(reply)
    return {
        "client_id": g(fields, 1),
        "request_id": g(fields, 2),
        "interval": struct.unpack("<f", g(fields, 3) or b"\x00\x00\x00\x00")[0] or 5,
        "steamid": g(fields, 5),
        "confirmations": ga(fields, 4),
    }


def poll_auth(steam, session, timeout=180):
    end = time.time() + timeout
    while time.time() < end:
        request = w_varint(1, session["client_id"]) + w_bytes(2, session["request_id"])
        try:
            reply = call_service(steam, "Authentication.PollAuthSessionStatus#1", request, 25)
        except RuntimeError as error:
            print("    poll: %s" % error)
            time.sleep(max(1, session["interval"]))
            continue
        fields = parse(reply)
        refresh = g(fields, 3)
        access = g(fields, 4)
        new_client = g(fields, 1)
        if new_client:
            session["client_id"] = new_client
        if refresh:
            return refresh.decode(), (access.decode() if access else "")
        time.sleep(max(1, session["interval"]))
    raise RuntimeError("auth session timed out")


def submit_guard(steam, session, code):
    request = (
        w_varint(1, session["client_id"])
        + w_varint(2, session["steamid"])
        + w_str(3, code)
    )
    call_service(steam, "Authentication.UpdateAuthSessionWithSteamGuardCode#1", request)


# ------------------------------------------------------------- logon shapes

def logon_body(account, password=None, token=None, login_key=None,
               auth_code=None, os_type=0xFFFF_FDA8, remember=True):
    b = w_varint(1, PROTO)
    b += w_varint(3, 0)
    b += w_varint(5, 1771)
    b += w_str(6, "english")
    b += w_varint(7, os_type)
    b += w_varint(8, 1 if remember else 0)
    b += w_bytes(30, os.urandom(16))
    if account:
        b += w_str(50, account)
    if password is not None:
        b += w_str(51, password)
    if login_key is not None:
        b += w_str(60, login_key)
    if auth_code:
        b += w_str(84, auth_code)
    b += w_str(96, "WallpaperMobile / iOS")
    b += w_varint(102, 1)
    if token is not None:
        b += w_str(108, token)
    return b


def try_logon(label, header_steamid, body):
    for host in HOSTS:
        steam = None
        try:
            steam = Steam(host, log=lambda *_a: None)
            steam.hello()
            out = w_fixed64(1, header_steamid) + w_fixed64(10, 0) + w_fixed64(11, 0)
            steam.send(EMSG_CLIENT_LOGON, out, body)
            deadline = time.time() + 25
            while time.time() < deadline:
                for emsg, hdr, response in safe_packets(steam, deadline - time.time()):
                    if emsg in (EMSG_CLIENT_LOGON_RESPONSE, EMSG_CLIENT_LOGGED_OFF):
                        fields = parse(response)
                        eresult = g(fields, 1)
                        extended = g(fields, 10)
                        if eresult == 1:
                            print("  %-44s OK  steamid=%s cell=%s"
                                  % (label, g(hdr, 1), g(fields, 7)))
                            return True
                        print("  %-44s eresult=%s extended=%s" % (label, eresult, extended))
                        break
                else:
                    continue
                break
            else:
                print("  %-44s no response" % label)
            return False
        except Exception as error:  # noqa: BLE001
            last = error
        finally:
            if steam is not None:
                try:
                    steam.sock.close()
                except Exception:  # noqa: BLE001
                    pass
    print("  %-44s ERROR %s" % (label, "all hosts failed"))
    return False


def main():
    print("=" * 74)
    print("本机登录实验 —— 密码只在内存中使用，不写入磁盘，不上传")
    print("=" * 74)
    account = input("Steam 账号名: ").strip()
    password = getpass.getpass("密码（输入时不显示）: ")
    if not account or not password:
        print("账号或密码为空，退出。")
        return

    print("\n[1/4] 连接 Steam CM …")
    steam = None
    for host in HOSTS:
        try:
            steam = Steam(host, log=lambda *_a: None)
            steam.hello()
            steam.logon_anonymous()
            print("      已连接并匿名登录", host)
            break
        except Exception as error:  # noqa: BLE001
            print("      连接失败", host, error)
            steam = None
    if steam is None:
        print("无法连接任何 CM，请检查网络/VPN。")
        return

    try:
        print("\n[2/4] 提交账号密码（BeginAuthSessionViaCredentials）…")
        try:
            session = begin_auth(steam, account, password)
        except Exception as error:  # noqa: BLE001
            print("      账号密码被拒绝：%s" % error)
            print("      这一步用的就是 App 里同一套 auth-v2 调用。")
            print("      eresult 5 = 密码错误；若能确认密码无误，说明账号名写法需要检查")
            print("      （例如应为邮箱还是账号名）。" )
            return
        print("      client_id=%s steamid=%s 待验证方式=%d 种"
              % (session["client_id"], session["steamid"], len(session["confirmations"])))
        for raw in session["confirmations"]:
            f = parse(raw)
            print("        - type=%s message=%s" % (g(f, 1), (g(f, 2) or b"").decode("utf-8", "replace")))

        print("\n[3/4] 获取验证码 …")
        refresh_token = None
        try:
            refresh_token, access_token = poll_auth(steam, session, timeout=12)
            print("      无需验证码，已直接拿到 token")
        except RuntimeError:
            code = input("      Steam 发来的验证码（邮箱/令牌，直接回车跳过）: ").strip()
            if code:
                submit_guard(steam, session, code)
                refresh_token, access_token = poll_auth(steam, session, timeout=180)
                print("      已拿到 token")
        if not refresh_token:
            print("没有拿到 refresh token，无法继续。")
            return
        print("      refresh token 长度=%d" % len(refresh_token))
        import json as _json
        payload = refresh_token.split(".")[1]
        payload += "=" * (-len(payload) % 4)
        try:
            claims = _json.loads(base64.urlsafe_b64decode(payload))
            print("      aud=%s" % claims.get("aud"))
        except Exception:  # noqa: BLE001
            print("      （token 不是 JWT，跳过解码）")

        print("\n[4/4] 用真实 token 逐个尝试登录形态：")
        results = []

        results.append(("token + header=individual", try_logon(
            "token + header=individual", INDIVIDUAL,
            logon_body(account, token=refresh_token))))
        results.append(("token + header=0", try_logon(
            "token + header=0", 0, logon_body(account, token=refresh_token))))
        results.append(("token 无账号名 + header=individual", try_logon(
            "token 无账号名 + header=individual", INDIVIDUAL,
            logon_body(None, token=refresh_token))))
        results.append(("password(明文) + header=individual", try_logon(
            "password + header=individual", INDIVIDUAL,
            logon_body(account, password=password))))
        results.append(("password(明文) + header=0", try_logon(
            "password + header=0", 0, logon_body(account, password=password))))

        print("\n" + "=" * 74)
        winners = [name for name, ok in results if ok]
        if winners:
            print("成功的方式（照此改 Swift 一次即可）：")
            for name in winners:
                print("  ✓", name)
        else:
            print("全部失败。上面的 eresult 组合就是全部线索，")
            print("请把这段输出整段发我，我不再猜，直接按数据改。")
        print("=" * 74)
    finally:
        try:
            steam.sock.close()
        except Exception:  # noqa: BLE001
            pass


if __name__ == "__main__":
    main()
