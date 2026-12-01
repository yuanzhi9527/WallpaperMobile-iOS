"""Finds the remaining difference between our logon and SteamKit2's.

Progress so far, from the device log:

    1:eresult=5 10:eresult_extended=5 24=0 25=0

`eresult_extended` is now present, so the header fix worked and Steam is actually
evaluating the credentials. The question is now narrow: what else does SteamKit2
send that we do not?

SteamKit2 `SteamUser.LogOn` sets these on the proto header:

    logon.ProtoHeader.client_sessionid = 0;
    logon.ProtoHeader.steamid = SteamID(0, DesktopInstance, Public, Individual);

and these on the body: protocol_version, obfuscated_private_ip, deprecated_
obfustucated_private_ip (""Legacy field, Steam client still sets it""),
client_sessionid, account_name, password, should_remember_password,
client_os_type, client_language, cell_id, steam2_ticket_request,
client_package_version=1771, supports_rate_limit_response, machine_name,
machine_id, auth_code, two_factor_code, access_token.

Our request has all of those except `client_sessionid` (header field 2, we send it
as absent/0) and `steam2_ticket_request`. The probe varies one input at a time
against a deliberately wrong password, which is enough to see which combination
changes the answer:

  V1  exact SteamKit2 shape, wrong password
  V2  V1 + client_sessionid=0 explicit (header field 2 present)
  V3  V1 + steam2_ticket_request=0 explicit
  V4  V1 + account instance variations (console instance)
  V5  V1 but os type windows (16) instead of iOS
  V6  V1 but with an auth_code supplied (wrong code)

Reading: whatever makes Vx differ from V1 is a field we must send too. If nothing
differs, the remaining cause is outside the message (rate limit / account state)
and the log should say so instead of blaming the password.

Usage:  python Tools/probe/probe_logon_shape_v2.py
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
WRONG_PASSWORD = "wm-wrong-password-probe-991"

PUBLIC = 1
INDIVIDUAL = 1
DESKTOP_INSTANCE = 1
CONSOLE_INSTANCE = 2

NAMES = {1: "eresult", 2: "legacy_heartbeat", 3: "heartbeat", 6: "account_flags",
         7: "cell_id", 8: "email_domain", 9: "steam2_ticket", 10: "eresult_extended",
         12: "cell_id_ping_threshold", 20: "client_supplied_steamid",
         24: "loginfailures", 25: "disconnects", 27: "client_instance_id",
         30: "token_id", 32: "login_credential_type"}


def steamid(account_id, instance, universe, account_type):
    return ((universe & 0xFF) << 56) | ((account_type & 0xFF) << 52) \
        | ((instance & 0xFFFFF) << 32) | (account_id & 0xFFFFFFFF)


def body_steamkit(password, os_type=16, auth_code=None, two_factor=None,
                  remember=True, steam2_ticket_request=False):
    """Mirrors SteamKit2's CMsgClientLogon field by field."""
    b = w_varint(1, PROTO)                       # protocol_version
    b += w_varint(3, 0)                          # cell_id (0 -> let Steam choose)
    b += w_varint(5, 1771)                       # client_package_version
    b += w_str(6, "english")                     # client_language
    b += w_varint(7, os_type)                    # client_os_type
    b += w_varint(8, 1 if remember else 0)       # should_remember_password
    b += w_varint(88, 1 if steam2_ticket_request else 0)  # steam2_ticket_request
    b += w_bytes(30, os.urandom(16))             # machine_id
    b += w_str(50, ACCOUNT)                      # account_name
    if password is not None:
        b += w_str(51, password)                 # password (plaintext)
    if auth_code:
        b += w_str(84, auth_code)                # auth_code
    if two_factor:
        b += w_str(101, two_factor)              # two_factor_code
    b += w_str(96, "WallpaperMobile / iOS")      # machine_name
    b += w_varint(102, 1)                        # supports_rate_limit_response
    return b


def header(job=0, steam_id=0, session=None, name=""):
    out = b""
    out += w_fixed64(1, steam_id)
    if session is not None:
        out += w_varint(2, session)
    out += w_fixed64(10, job)
    out += w_fixed64(11, 0)
    if name:
        out += w_str(12, name)
    return out


def attempt(label, header_steamid, body, session=None):
    steam = None
    try:
        steam = Steam(HOST, log=lambda *_a: None)
        steam.hello()
        steam.send(EMSG_CLIENT_LOGON, header(steam_id=header_steamid, session=session), body)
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
                    print("  %-44s emsg=%d %s" % (label, emsg, rendered))
                    return
        print("  %-44s no response" % label)
    except Exception as error:  # noqa: BLE001
        print("  %-44s ERROR %s" % (label, error))
    finally:
        if steam is not None:
            try:
                steam.sock.close()
            except Exception:  # noqa: BLE001
                pass


def main():
    individual = steamid(0, DESKTOP_INSTANCE, PUBLIC, INDIVIDUAL)
    console = steamid(0, CONSOLE_INSTANCE, PUBLIC, INDIVIDUAL)
    print("host:", HOST)
    print("desktop steamid=%#018x console steamid=%#018x" % (individual, console))
    print()

    attempt("V1 exact SteamKit2 shape", individual, body_steamkit(WRONG_PASSWORD))
    time.sleep(1.5)
    attempt("V2 +client_sessionid=0 (header f2)", individual,
            body_steamkit(WRONG_PASSWORD), session=0)
    time.sleep(1.5)
    attempt("V3 +steam2_ticket_request=0", individual,
            body_steamkit(WRONG_PASSWORD, steam2_ticket_request=False))
    time.sleep(1.5)
    attempt("V4 console instance", console, body_steamkit(WRONG_PASSWORD))
    time.sleep(1.5)
    attempt("V5 os=windows(16)", individual, body_steamkit(WRONG_PASSWORD, os_type=16))
    time.sleep(1.5)
    attempt("V6 with wrong auth_code", individual,
            body_steamkit(WRONG_PASSWORD, auth_code="ABCDE"))
    time.sleep(1.5)
    attempt("V7 no credentials at all", individual, body_steamkit(None))

    print()
    print("Anything that differs from V1 is a field we are missing. If everything")
    print("matches V1, the cause is not the message shape.")


if __name__ == "__main__":
    main()
