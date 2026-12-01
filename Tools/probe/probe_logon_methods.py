"""Probes whether legacy password logon still exists, without any real password.

Why: the device log shows

    密码 Logon 请求[明文]：... 50:account_name="yuanzhi592" 51:password(len=11) ...
    密码 Logon 响应[明文]：1:eresult=5 24=0 25=0
    密码 Logon 请求[RSA] ：... 51:password(len=342) ...
    密码 Logon 响应[RSA] ：1:eresult=5 24=0 25=0

Both encodings fail identically, while an anonymous logon on the very same
transport succeeds. That leaves two explanations:

  a) Steam no longer evaluates password logon at all, or
  b) our credential field is being read but rejected for a reason we cannot see.

This distinguishes them with a wrong password and a nonexistent account, so no
real credential is ever needed:

  P1  GetPasswordRSAPublicKey for a real-looking account
  P2  GetPasswordRSAPublicKey for a nonexistent account
  P3  password logon, real account, deliberately wrong password, os=windows
  P4  password logon, real account, deliberately wrong password, os=iOS
  P5  password logon, nonexistent account, wrong password
  P6  password logon, real account, no password field at all

If P3..P6 all come back as the same `eresult=5`, the method is rejected before
credentials are examined (case a) and the login has to be built on
IAuthenticationService tokens. If they differ, the password field is genuinely
being read (case b) and the device log's exact numbers tell us where.

Usage:  python Tools/probe/probe_logon_methods.py
"""

import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from steam_client_ref import (  # noqa: E402
    EMSG_CLIENT_LOGGED_OFF,
    EMSG_CLIENT_LOGON,
    EMSG_CLIENT_LOGON_RESPONSE,
    PROTO,
    Steam,
    parse,
    w_bytes,
    w_str,
    w_varint,
)

HOST = "cmp1-hkg1.steamserver.net"
REAL_ACCOUNT = "yuanzhi592"
FAKE_ACCOUNT = "wm_probe_nonexistent_zzz_9999"
WRONG_PASSWORD = "wm-definitely-not-the-password-42"

OS_WINDOWS = 16
OS_IOS = 0xFFFF_FDA8  # EOSType.IOSUnknown as Steam sends it

RESPONSE_NAMES = {
    1: "eresult",
    2: "legacy_heartbeat",
    3: "heartbeat",
    4: "deprecated_public_ip",
    5: "rtime32_server_time",
    6: "account_flags",
    7: "cell_id",
    8: "email_domain",
    9: "steam2_ticket",
    10: "eresult_extended",
    12: "cell_id_ping_threshold",
    14: "vanity_url",
    20: "client_supplied_steamid",
    21: "ip_country_code",
    24: "loginfailures_to_migrate",
    25: "disconnects_to_migrate",
    27: "client_instance_id",
    30: "token_id",
    31: "family_group_id",
    32: "login_credential_type",
}


def describe(body):
    fields = parse(body)
    if not fields:
        return "(empty)"
    parts = []
    for num, _wire, value in fields:
        name = RESPONSE_NAMES.get(num, str(num))
        if isinstance(value, bytes):
            try:
                text = value.decode("utf-8")
                if text.isprintable() and text:
                    parts.append('%s="%s"' % (name, text))
                    continue
            except UnicodeDecodeError:
                pass
            parts.append("%s(len=%d)" % (name, len(value)))
        else:
            parts.append("%s=%d" % (name, value))
    return " ".join(parts)


def build_logon(account, password, os_type, include_password=True):
    body = w_varint(1, PROTO)
    body += w_varint(3, 0)
    body += w_varint(5, 1771)
    body += w_str(6, "english")
    body += w_varint(7, os_type)
    body += w_varint(8, 1)
    body += w_bytes(30, os.urandom(16))
    body += w_str(50, account)
    if include_password and password is not None:
        body += w_str(51, password)
    body += w_str(96, "WallpaperMobile / iOS")
    body += w_varint(102, 1)
    return body


def fetch_rsa_key(account):
    steam = Steam(HOST, log=lambda *_a: None)
    try:
        steam.hello()
        reply = steam.call(
            "Authentication.GetPasswordRSAPublicKey#1", w_str(1, account), deadline=25
        )
        fields = parse(reply)
        modulus = next((v for f, _w, v in fields if f == 2), b"")
        exponent = next((v for f, _w, v in fields if f == 3), b"")
        timestamp = next((v for f, _w, v in fields if f == 4), 0)
        return "%d bytes modulus, %s exponent, timestamp=%s" % (
            len(modulus),
            exponent.decode() if isinstance(exponent, bytes) else exponent,
            timestamp,
        )
    except Exception as error:  # noqa: BLE001 - a probe reports whatever happens
        return "FAILED: %s" % error
    finally:
        try:
            steam.sock.close()
        except Exception:  # noqa: BLE001
            pass


def try_password_logon(label, account, password, os_type, include_password=True):
    steam = None
    try:
        steam = Steam(HOST, log=lambda *_a: None)
        steam.hello()
        body = build_logon(account, password, os_type, include_password)
        steam.send(EMSG_CLIENT_LOGON, steam.header(steam_id=0), body)
        deadline = time.time() + 25
        while time.time() < deadline:
            for emsg, _hdr, response in steam.packets(deadline - time.time()):
                if emsg in (EMSG_CLIENT_LOGON_RESPONSE, EMSG_CLIENT_LOGGED_OFF):
                    return "emsg=%d %s" % (emsg, describe(response))
        return "no response"
    except Exception as error:  # noqa: BLE001
        return "ERROR: %s" % error
    finally:
        if steam is not None:
            try:
                steam.sock.close()
            except Exception:  # noqa: BLE001
                pass


def main():
    print("host:", HOST)
    print()
    print("P1 RSA key, real-looking account :", fetch_rsa_key(REAL_ACCOUNT))
    print("P2 RSA key, nonexistent account  :", fetch_rsa_key(FAKE_ACCOUNT))
    print()
    tests = [
        ("P3 wrong password, real account, windows",
         REAL_ACCOUNT, WRONG_PASSWORD, OS_WINDOWS, True),
        ("P4 wrong password, real account, iOS",
         REAL_ACCOUNT, WRONG_PASSWORD, OS_IOS, True),
        ("P5 wrong password, nonexistent account",
         FAKE_ACCOUNT, WRONG_PASSWORD, OS_WINDOWS, True),
        ("P6 no password field at all",
         REAL_ACCOUNT, None, OS_WINDOWS, False),
    ]
    for label, account, password, os_type, include in tests:
        print("%-46s %s" % (label + ":", try_password_logon(label, account, password, os_type, include)))
        time.sleep(1.5)
    print()
    print("If P3..P6 are all 'eresult=5', Steam rejects the method before looking")
    print("at the password, and login must be built on IAuthenticationService.")


if __name__ == "__main__":
    main()
