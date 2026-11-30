"""Reference Steam CM client (Python) used to validate the Swift port.

Wire facts verified here:
  * wss://<cm>:443/cmsocket/, binary frames, message = u32 emsg|0x80000000, u32 hdr_len, hdr, body
  * first message: CMsgClientHello(9805) { protocol_version }
  * batched packets arrive as CMsgMulti(1) { size_unzipped, gzip(message_body) },
    message_body = repeated [u32 len][envelope]
  * unified service call: EMsg 151, header.target_job_name = "Service.Method#1",
    header.jobid_source = job, body = request proto; reply EMsg 147 with jobid_target == job
"""

import base64
import gzip
import os
import socket
import ssl
import struct
import sys
import time

PROTO = 65581
ANON = (1 << 56) | (10 << 52)
EMSG_MULTI = 1
EMSG_SERVICE = 146
EMSG_SERVICE_RESPONSE = 147
EMSG_CLIENT_LOGON_RESPONSE = 751
EMSG_CLIENT_LOGGED_OFF = 757
EMSG_CLIENT_LOGON = 5514
EMSG_CLIENT_HELLO = 9805
EMSG_SERVICE_CALL = 151
APP_ID = 431960


# ---------------------------------------------------------------- protobuf


def varint(n):
    out = bytearray()
    while True:
        b = n & 0x7F
        n >>= 7
        if n:
            out.append(b | 0x80)
        else:
            out.append(b)
            return bytes(out)


def w_varint(f, v):
    if not v:
        return b""
    return varint(f << 3) + varint(v & 0xFFFFFFFFFFFFFFFF)


def w_bytes(f, v):
    return varint(f << 3 | 2) + varint(len(v)) + v


def w_str(f, v):
    return w_bytes(f, v.encode())


def w_fixed64(f, v):
    if not v:
        return b""
    return varint(f << 3 | 1) + struct.pack("<Q", v & 0xFFFFFFFFFFFFFFFF)


def rv(buf, i):
    shift = 0
    n = 0
    while True:
        b = buf[i]
        i += 1
        n |= (b & 0x7F) << shift
        if not b & 0x80:
            return n, i
        shift += 7


def parse(buf):
    out = []
    i = 0
    while i < len(buf):
        key, i = rv(buf, i)
        f, w = key >> 3, key & 7
        if w == 0:
            v, i = rv(buf, i)
        elif w == 1:
            v = struct.unpack("<Q", buf[i : i + 8])[0]
            i += 8
        elif w == 2:
            n, i = rv(buf, i)
            v = buf[i : i + n]
            i += n
        elif w == 5:
            v = struct.unpack("<I", buf[i : i + 4])[0]
            i += 4
        elif w == 3:
            raise ValueError("groups unsupported")
        else:
            raise ValueError("wire %d" % w)
        out.append((f, w, v))
    return out


def g(fields, num, default=None):
    for f, _w, v in fields:
        if f == num:
            return v
    return default


def ga(fields, num):
    return [v for f, _w, v in fields if f == num]


def text(v):
    return v.decode("utf-8", "replace") if isinstance(v, bytes) else v


# ---------------------------------------------------------------- transport


class Steam:
    def __init__(self, host, log=print):
        self.log = log
        ctx = ssl.create_default_context()
        sock = socket.create_connection((host, 443), timeout=25)
        self.sock = ctx.wrap_socket(sock, server_hostname=host)
        key = base64.b64encode(os.urandom(16)).decode()
        self.sock.sendall(
            (
                "GET /cmsocket/ HTTP/1.1\r\n"
                f"Host: {host}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                f"Sec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n\r\n"
            ).encode()
        )
        buf = b""
        while b"\r\n\r\n" not in buf:
            buf += self.sock.recv(4096)
        if b" 101 " not in buf.split(b"\r\n")[0]:
            raise IOError("bad handshake")
        self.buf = buf.split(b"\r\n\r\n", 1)[1]
        self.steam_id = 0
        self.job = 0x5745000000000000

    def _fill(self, n):
        self.sock.settimeout(30)
        while len(self.buf) < n:
            chunk = self.sock.recv(65536)
            if not chunk:
                raise IOError("closed")
            self.buf += chunk

    def _send_frame(self, payload):
        h = bytearray([0x82])
        n = len(payload)
        if n < 126:
            h.append(0x80 | n)
        elif n < 65536:
            h.append(0x80 | 126)
            h += struct.pack(">H", n)
        else:
            h.append(0x80 | 127)
            h += struct.pack(">Q", n)
        mask = os.urandom(4)
        h += mask
        self.sock.sendall(bytes(h) + bytes(b ^ mask[i % 4] for i, b in enumerate(payload)))

    def _recv_frame(self):
        self._fill(2)
        op = self.buf[0] & 0x0F
        n = self.buf[1] & 0x7F
        i = 2
        if n == 126:
            self._fill(4)
            n = struct.unpack(">H", self.buf[2:4])[0]
            i = 4
        elif n == 127:
            self._fill(10)
            n = struct.unpack(">Q", self.buf[2:10])[0]
            i = 10
        self._fill(i + n)
        payload = self.buf[i : i + n]
        self.buf = self.buf[i + n :]
        return op, payload

    def header(self, steam_id=None, job=0, target_job=0, name="", session=0):
        sid = self.steam_id if steam_id is None else steam_id
        out = b""
        out += w_fixed64(1, sid)
        out += w_varint(2, session)
        out += w_fixed64(10, job)
        out += w_fixed64(11, target_job)
        out += w_str(12, name)
        return out

    def send(self, emsg, hdr, body=b""):
        self._send_frame(struct.pack("<II", emsg | 0x80000000, len(hdr)) + hdr + body)

    def next_job(self):
        self.job += 1
        return self.job

    def packets(self, timeout=30):
        """Yield (emsg, header_fields, body) expanding CMsgMulti."""
        self.sock.settimeout(timeout)
        op, payload = self._recv_frame()
        while op != 2:
            if op == 8:
                raise IOError("server closed")
            op, payload = self._recv_frame()
        emsg, hdr_len = struct.unpack("<II", payload[:8])
        emsg &= 0x7FFFFFFF
        hdr = parse(payload[8 : 8 + hdr_len])
        body = payload[8 + hdr_len :]
        if emsg == EMSG_MULTI:
            fields = parse(body)
            raw = g(fields, 2) or b""
            if g(fields, 1):
                raw = gzip.decompress(raw)
            i = 0
            out = []
            while i + 4 <= len(raw):
                n = struct.unpack("<I", raw[i : i + 4])[0]
                i += 4
                chunk = raw[i : i + n]
                i += n
                e2, h2 = struct.unpack("<II", chunk[:8])
                e2 &= 0x7FFFFFFF
                out.append((e2, parse(chunk[8 : 8 + h2]), chunk[8 + h2 :]))
            return out
        return [(emsg, hdr, body)]

    # ------------------------------------------------------------ operations

    def hello(self):
        self.send(EMSG_CLIENT_HELLO, self.header(steam_id=0), w_varint(1, PROTO))

    def logon_anonymous(self, deadline=40):
        body = (
            w_varint(1, PROTO)
            + w_varint(7, 16)  # client_os_type (16 = windows10; server ignores for anon)
            + w_str(6, "english")
            + w_bytes(30, os.urandom(16))
        )
        self.send(EMSG_CLIENT_LOGON, self.header(steam_id=ANON), body)
        end = time.time() + deadline
        while time.time() < end:
            for emsg, hdr, rbody in self.packets(end - time.time()):
                if emsg in (EMSG_CLIENT_LOGON_RESPONSE, EMSG_CLIENT_LOGGED_OFF):
                    f = parse(rbody)
                    result = g(f, 1, 0)
                    self.log(f"[logon] eresult={result}")
                    if result != 1:
                        raise RuntimeError("logon rejected: %d" % result)
                    self.steam_id = g(hdr, 1) or self.steam_id
                    self.log("[logon] steamid=%#x cell=%s" % (self.steam_id, g(f, 7)))
                    return
        raise RuntimeError("no logon response")

    def call(self, service_method, request, deadline=40):
        job = self.next_job()
        self.send(EMSG_SERVICE_CALL, self.header(job=job, name=service_method), request)
        end = time.time() + deadline
        while time.time() < end:
            for emsg, hdr, rbody in self.packets(end - time.time()):
                if g(hdr, 11) == job or (g(hdr, 12) or b"") == service_method.encode():
                    if emsg in (EMSG_SERVICE, EMSG_SERVICE_RESPONSE):
                        return rbody
                if emsg == EMSG_CLIENT_LOGGED_OFF:
                    raise RuntimeError("logged off during call")
        raise RuntimeError("no response for " + service_method)


# ---------------------------------------------------------------- app level


def query(steam, search="", page=1, page_size=20, sort=0, cursor=""):
    req = (
        w_varint(1, 1)
        + w_varint(2, page)
        + w_varint(3, page_size)
        + w_varint(5, APP_ID)
        + w_str(11, search)
        + w_varint(16, 0)
        + w_varint(17, 1)  # return_vote_data
        + w_varint(18, 1)  # return_tags
        + w_varint(20, 1)  # return_previews
        + w_varint(22, 1)  # return_short_description
        + w_varint(33, 6)  # schinese
        + w_varint(37, 1)  # return_details
        + (w_str(39, cursor) if cursor else b"")
    )
    body = steam.call("PublishedFile.QueryFiles#1", req)
    f = parse(body)
    items = ga(f, 2)
    print(f"[query] total={g(f,1)} returned={len(items)} next_cursor={g(f,3)!r}")
    for raw in items[:5]:
        d = parse(raw)
        votes = parse(g(d, 55) or b"")
        tags = [text(g(parse(t), 0)) for t in ga(d, 52)]
        print(
            "  -",
            g(d, 2),
            "|",
            text(g(d, 16))[:38],
            "| %.1fMB" % ((g(d, 8) or 0) / 2**20),
            "| score=%s" % (g(votes, 1) if votes else "-"),
            "| hcontent=%#x" % (g(d, 14) or 0),
            "| tags=%s" % ",".join(tags[:4]),
        )
    return items


def main():
    host = sys.argv[1] if len(sys.argv) > 1 else "cmp1-hkg1.steamserver.net"
    steam = Steam(host)
    print("[+] ws connected")
    steam.hello()
    steam.logon_anonymous()
    try:
        query(steam, search=sys.argv[2] if len(sys.argv) > 2 else "")
    finally:
        steam.sock.close()


if __name__ == "__main__":
    main()