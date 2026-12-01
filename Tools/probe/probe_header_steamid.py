"""Tests whether the CM header steamid decides whether credentials are examined.

SteamKit2's `SteamUser.LogOn` (the reference implementation; JavaSteam, which the
Android app uses, is its port) does this before sending a password logon:

    SteamID steamId = new SteamID( details.AccountID, details.AccountInstance,
                                   Client.Universe, EAccountType.Individual );
    logon.ProtoHeader.client_sessionid = 0;
    logon.ProtoHeader.steamid = steamId.ConvertToUInt64();
    logon.Body.account_name = details.Username;
    logon.Body.password = details.Password;          // plaintext

With the defaults (AccountID 0, DesktopInstance 1, Universe Public 1,
EAccountType Individual 1) that header steamid is

    (1 << 56) | (1 << 52) | (1 << 32) = 0x0110000100000000

Our Swift client sends header.steamID = 0 for every non-anonymous logon, and every
such attempt came back `eresult=5`. The anonymous logon, which sets a proper
anon header steamid, succeeds on the same transport -- so the header is the one
input that differs between the working and failing cases.

This probe isolates it without needing any real password:

  H1  header steamid = 0            + no password field
  H2  header steamid = 0x0110000100000000 + no password field
  H3  header steamid = 0            + wrong password
  H4  header steamid = 0x0110000100000000 + wrong password

If H1 and H2 answer differently, the header steamid is what makes Steam accept
the request as a credential logon, and the Swift fix is to send it.

Usage:  python Tools/probe/probe_header_steamid.py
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
ACCOUNT = "yuanzhi592"
INDIVIDUAL = (1 << 56) | (1 << 52) | (1 << 32)  # 0x0110000100000000
ANON = (1 << 56) | (10 << 52)
WRONG_PASSWORD = "wm-wrong-password-probe-991"

NAMES = {1: "eresult", 3: "heartbeat", 6: "account_flags", 7: "cell_id",
         8: "email_domain", 10: "eresult_extended", 24: "loginfailures",
         25: "disconnects", 30: "token_id", 32: "login_credential_type"}


def build(account, password, os_type=16):
    body = w_varint(1, PROTO)
    body += w_varint(3, 0)
    body += w_varint(5, 1771)
    body += w_str(6, "english")
    body += w_varint(7, os_type)
    body += w_varint(8, 1)
    body += w_bytes(30, os.urandom(16))
    body += w_str(50, account)
    if password is not None:
        body += w_str(51, password)
    body += w_str(96, "probe")
    body += w_varint(102, 1)
    return body


def attempt(label, header_steamid, body):
    steam = None
    try:
        steam = Steam(HOST, log=lambda *_a: None)
        steam.hello()
        steam.send(EMSG_CLIENT_LOGON, steam.header(steam_id=header_steamid), body)
        deadline = time.time() + 25
        while time.time() < deadline:
            for emsg, hdr, response in steam.packets(deadline - time.time()):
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
    print("host:", HOST)
    print("header magic: individual=%#018x anon=%#018x" % (INDIVIDUAL, ANON))
    print()
    print("A. no password field at all (isolates the header alone)")
    attempt("H1 header=0, no password", 0, build(ACCOUNT, None))
    time.sleep(1.5)
    attempt("H2 header=individual, no password", INDIVIDUAL, build(ACCOUNT, None))
    time.sleep(1.5)

    print()
    print("B. wrong password, header varies")
    attempt("H3 header=0, wrong password", 0, build(ACCOUNT, WRONG_PASSWORD))
    time.sleep(1.5)
    attempt("H4 header=individual, wrong password", INDIVIDUAL, build(ACCOUNT, WRONG_PASSWORD))
    time.sleep(1.5)

    print()
    print("C. control: anonymous logon with the anon header still works")
    anon_body = (w_varint(1, PROTO) + w_varint(7, 16) + w_str(6, "english")
                 + w_bytes(30, os.urandom(16)))
    attempt("H5 header=anon, no credentials", ANON, anon_body)

    print()
    print("Read it this way: H2/H4 differing from H1/H3 means the header steamid")
    print("is what makes Steam treat the message as a credential logon.")


if __name__ == "__main__":
    main()
