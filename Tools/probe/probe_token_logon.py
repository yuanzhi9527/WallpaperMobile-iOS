"""Checks whether the access-token logon path is live, now that the header is fixed.

Two facts from the probes so far:

  * header.steamid = 0            -> eresult=5, no eresult_extended  (rejected before
                                                                     credentials)
  * header.steamid = individual   -> eresult=5, eresult_extended=5

and with the fixed header, a request carrying NO credentials at all answers exactly
the same as one carrying a deliberately wrong password. So for this account the
legacy password path returns a constant rejection: Steam is not comparing the
password. That matches the earlier finding that the same password authenticated
fine through `Authentication.BeginAuthSessionViaCredentials`.

What matters now is whether `access_token` (field 108) is a live path, because the
app already obtains tokens with `aud=[client,web,...]`. A live path can be told
apart from a dead one by the error it gives for a token that is structurally valid
but not issued by Steam:

  K1  access_token = garbage, header = individual, account_name set
  K2  access_token = garbage, header = individual, no account_name
  K3  access_token = "" (empty field), header = individual
  K4  password = garbage (control, known constant rejection)
  K5  login_key = garbage, header = individual

If K1/K2 differ from K4, the token path is live and the app should use the token it
already has instead of the password.

Usage:  python Tools/probe/probe_token_logon.py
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
    w_fixed64,
    w_str,
    w_varint,
)

HOST = "cmp1-hkg1.steamserver.net"
ACCOUNT = "yuanzhi592"
INDIVIDUAL = (1 << 56) | (1 << 52) | (1 << 32)
GARBAGE = "eyJhbGciOiJSUzI1NiJ9." + "ZmFrZS10b2tlbi1ub3QtaXNzdWVkLWJ5LXN0ZWFt" * 4 + ".c2ln"

NAMES = {1: "eresult", 3: "heartbeat", 6: "account_flags", 7: "cell_id",
         8: "email_domain", 10: "eresult_extended", 20: "client_supplied_steamid",
         24: "loginfailures", 25: "disconnects", 30: "token_id",
         32: "login_credential_type"}


def base_body():
    b = w_varint(1, PROTO)
    b += w_varint(3, 0)
    b += w_varint(5, 1771)
    b += w_str(6, "english")
    b += w_varint(7, 16)
    b += w_varint(8, 1)
    b += w_bytes(30, os.urandom(16))
    b += w_str(96, "WallpaperMobile / iOS")
    b += w_varint(102, 1)
    return b


def attempt(label, body):
    steam = None
    try:
        steam = Steam(HOST, log=lambda *_a: None)
        steam.hello()
        out = w_fixed64(1, INDIVIDUAL) + w_fixed64(10, 0) + w_fixed64(11, 0)
        steam.send(EMSG_CLIENT_LOGON, out, body)
        deadline = time.time() + 25
        while time.time() < deadline:
            for emsg, _hdr, response in steam.packets(deadline - time.time()):
                if emsg in (EMSG_CLIENT_LOGON_RESPONSE, EMSG_CLIENT_LOGGED_OFF):
                    fields = parse(response)
                    rendered = " ".join(
                        "%s=%s" % (
                            NAMES.get(num, str(num)),
                            value.decode("utf-8", "replace")
                            if isinstance(value, bytes) and value.isascii()
                            else (len(value) if isinstance(value, bytes) else value),
                        )
                        for num, _wire, value in fields
                    )
                    print("  %-46s emsg=%d %s" % (label, emsg, rendered))
                    return
        print("  %-46s no response" % label)
    except Exception as error:  # noqa: BLE001
        print("  %-46s ERROR %s" % (label, error))
    finally:
        if steam is not None:
            try:
                steam.sock.close()
            except Exception:  # noqa: BLE001
                pass


def main():
    print("host:", HOST, " header steamid=%#018x" % INDIVIDUAL)
    print()
    attempt("K1 access_token garbage + account_name",
            base_body() + w_str(50, ACCOUNT) + w_str(108, GARBAGE))
    time.sleep(1.5)
    attempt("K2 access_token garbage, no account_name",
            base_body() + w_str(108, GARBAGE))
    time.sleep(1.5)
    attempt("K3 access_token empty field",
            base_body() + w_str(50, ACCOUNT) + w_str(108, ""))
    time.sleep(1.5)
    attempt("K4 password garbage (control)",
            base_body() + w_str(50, ACCOUNT) + w_str(51, "definitely-wrong-42"))
    time.sleep(1.5)
    attempt("K5 login_key garbage",
            base_body() + w_str(50, ACCOUNT) + w_str(60, "garbage-login-key"))
    print()
    print("K1/K2 differing from K4 means the token path is live.")


if __name__ == "__main__":
    main()
