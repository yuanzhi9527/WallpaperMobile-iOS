"""Confirms the decisive finding: legacy password logon is rejected before the
password is examined.

P6 in `probe_logon_methods.py` sends a logon with NO password field at all and
gets the same `eresult=5` as a wrong password. That means Steam is not comparing
passwords here; it refuses the request outright. This script re-checks that one
case in isolation and prints every response field, so the claim in the report does
not rest on a single earlier run.

Usage:  python Tools/probe/confirm_no_password_field.py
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

NAMES = {
    1: "eresult", 3: "heartbeat", 6: "account_flags", 7: "cell_id",
    8: "email_domain", 10: "eresult_extended", 24: "loginfailures",
    25: "disconnects", 27: "client_instance_id", 30: "token_id",
    32: "login_credential_type",
}


def run(label, body):
    steam = Steam(HOST, log=lambda *_a: None)
    try:
        steam.hello()
        steam.send(EMSG_CLIENT_LOGON, steam.header(steam_id=0), body)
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
                    print("%-40s emsg=%d %s" % (label, emsg, rendered))
                    return
        print("%-40s no response" % label)
    finally:
        try:
            steam.sock.close()
        except Exception:  # noqa: BLE001
            pass


def main():
    common = (
        w_varint(1, PROTO)
        + w_varint(3, 0)
        + w_varint(5, 1771)
        + w_str(6, "english")
        + w_varint(7, 16)
        + w_varint(8, 1)
        + w_bytes(30, os.urandom(16))
        + w_str(50, "yuanzhi592")
        + w_str(96, "probe")
        + w_varint(102, 1)
    )

    print("host:", HOST)
    print()
    run("no password field at all", common)
    time.sleep(1.5)
    run("empty password string", common + w_str(51, ""))
    time.sleep(1.5)
    run("random password", common + w_str(51, "obviously-wrong-" + "z" * 12))
    print()
    print("All three landing on the same eresult means the password value is")
    print("never compared: the legacy path itself is refused.")


if __name__ == "__main__":
    main()
