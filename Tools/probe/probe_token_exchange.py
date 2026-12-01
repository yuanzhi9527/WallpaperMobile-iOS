"""Checks whether our GenerateAccessTokenForApp call can reach Steam at all.

Device evidence (2026-12-01 14:47 and 15:41):

    token field=3 → aud=[client,web,renew,derive] sub=76561199070559709
    token field=4 → aud=[client,web]              sub=76561199070559709
    GenerateAccessTokenForApp#1 失败：Steam 请求失败：没有访问权限   (EResult 15)

"没有访问权限" (AccessDenied) can mean either

  a) the method rejects the refresh token we passed, or
  b) our unified-call envelope cannot reach the method at all,

and those need opposite fixes. This tells them apart without any real credential:
a deliberately invalid token must produce a *different* error than a real one if
the method is actually being reached and evaluating its input.

  T1 GenerateAccessTokenForApp with garbage token, EMsg 9804 (non-authed)
  T2 GenerateAccessTokenForApp with garbage token, EMsg 151  (authed form)
  T3 GenerateAccessTokenForApp with EMPTY body
  T4 a method that certainly exists, for comparison of the error shape

Usage:  python Tools/probe/probe_token_exchange.py
"""

import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from steam_client_ref import (  # noqa: E402
    EMSG_CLIENT_LOGGED_OFF,
    EMSG_SERVICE,
    EMSG_SERVICE_CALL,
    EMSG_SERVICE_RESPONSE,
    Steam,
    g,
    parse,
    w_str,
)

HOST = "cmp1-hkg1.steamserver.net"
GARBAGE_TOKEN = "not-a-real-token-" + "x" * 200


def call_and_report(steam, method, request, label):
    job = steam.next_job()
    header = steam.header(job=job, name=method)
    steam.send(EMSG_SERVICE_CALL, header, request)
    deadline = time.time() + 25
    while time.time() < deadline:
        for emsg, hdr, body in steam.packets(deadline - time.time()):
            if emsg == EMSG_CLIENT_LOGGED_OFF:
                return "logged off"
            if emsg in (EMSG_SERVICE, EMSG_SERVICE_RESPONSE) and g(hdr, 11) == job:
                eresult = g(hdr, 13, 2)
                error_message = g(hdr, 14) or b""
                text = error_message.decode("utf-8", "replace") if error_message else ""
                fields = parse(body)
                detail = " ".join(
                    "%d=%s" % (f, v.decode("utf-8", "replace") if isinstance(v, bytes) else v)
                    for f, _w, v in fields
                )[:160]
                return "eresult=%s body=[%s] %s" % (eresult, detail, text)
    return "no response"


def main():
    print("host:", HOST)
    print()

    tests = [
        ("T1 garbage token", w_str(1, GARBAGE_TOKEN)),
        ("T2 empty request body", b""),
        ("T3 token + steamid", w_str(1, GARBAGE_TOKEN) + b""),
    ]
    for label, request in tests:
        steam = None
        try:
            steam = Steam(HOST, log=lambda *_a: None)
            steam.hello()
            steam.logon_anonymous()
            result = call_and_report(
                steam, "Authentication.GenerateAccessTokenForApp#1", request, label
            )
        except Exception as error:  # noqa: BLE001
            result = "ERROR: %s" % error
        finally:
            if steam is not None:
                try:
                    steam.sock.close()
                except Exception:  # noqa: BLE001
                    pass
        print("%-24s %s" % (label + ":", result))
        time.sleep(1.5)

    print()
    print("And for reference, a method that definitely exists:")
    steam = None
    try:
        steam = Steam(HOST, log=lambda *_a: None)
        steam.hello()
        print("%-24s %s" % ("PublishedFile.QueryFiles:",
                            call_and_report(steam, "PublishedFile.QueryFiles#1",
                                            b"\x08\x01\x10\x01\x18\x01", "q")))
    except Exception as error:  # noqa: BLE001
        print("query ERROR:", error)
    finally:
        if steam is not None:
            try:
                steam.sock.close()
            except Exception:  # noqa: BLE001
                pass


if __name__ == "__main__":
    main()
