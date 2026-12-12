#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""SSH over WebSocket transport: hand a WS connection to paramiko.
Tested against ssh.newelegant.com.hk (Cloudflare 443 -> Synology NAS sshd).
"""
import base64, hashlib, json, os, socket, ssl, struct, sys, threading, time
import paramiko

HOST = "ssh.newelegant.com.hk"
PORT = 443
UA = os.environ.get("ARTEX_UA", "Mozilla/5.0")
PROXY = os.environ.get("HTTPS_PROXY") or ""
CA = os.environ.get("SSL_CERT_FILE")


class WebSocketSocket:
    def __init__(self, tls, leftover=b""):
        self.s = tls
        self._buf = bytearray(leftover)
        self._pend = bytearray()          # decoded tunnel payload not yet consumed
        self._lock = threading.Lock()
        self.timeout = 20.0
        self.closed = False
        self._frag = None
        self._closed = False              # paramiko 5.x stop_thread() 会读 sock._closed

    def _recv_exact(self, n):
        while len(self._buf) < n:
            d = self.s.recv(65536)
            if not d:
                raise socket.error("ws eof")
            self._buf += d
        out = bytes(self._buf[:n]); del self._buf[:n]; return out

    def _read_frame(self):
        h = self._recv_exact(2)
        b0, b1 = h[0], h[1]
        fin, opcode, masked, ln = b0 & 0x80, b0 & 0x0F, b1 & 0x80, b1 & 0x7F
        if ln == 126: ln = struct.unpack(">H", self._recv_exact(2))[0]
        elif ln == 127: ln = struct.unpack(">Q", self._recv_exact(8))[0]
        mask = self._recv_exact(4) if masked else None
        payload = self._recv_exact(ln) if ln else b""
        if mask:
            payload = bytes(payload[i] ^ mask[i % 4] for i in range(len(payload)))
        return fin, opcode, payload

    def _send_frame(self, opcode, payload):
        if isinstance(payload, memoryview): payload = payload.tobytes()
        mask = os.urandom(4); n = len(payload)
        hdr = bytearray([0x80 | opcode])
        if n < 126: hdr.append(0x80 | n)
        elif n < 65536: hdr.append(0x80 | 126); hdr += struct.pack(">H", n)
        else: hdr.append(0x80 | 127); hdr += struct.pack(">Q", n)
        hdr += mask
        body = bytes(payload[i] ^ mask[i % 4] for i in range(n))
        with self._lock:
            self.s.sendall(bytes(hdr) + body)

    def send(self, data):
        self._send_frame(0x2, data); return len(data)

    def sendall(self, data):
        self.send(data)

    def recv(self, n):
        if self._pend:
            out = bytes(self._pend[:n]); del self._pend[:len(out)]; return out
        while True:
            if self.closed: return b""
            try:
                fin, opcode, payload = self._read_frame()
            except socket.timeout:
                raise
            except Exception:
                self.closed = True; return b""
            if opcode == 0x8:
                self.closed = True; return b""
            if opcode == 0x9:
                self._send_frame(0xA, payload); continue
            if opcode == 0xA:
                continue
            if opcode in (0x1, 0x2, 0x0):
                if not fin:
                    self._frag = payload if self._frag is None else self._frag + payload
                    continue
                if self._frag is not None:
                    payload = self._frag + payload; self._frag = None
                self._pend += payload
                out = bytes(self._pend[:n]); del self._pend[:len(out)]; return out

    def settimeout(self, t):
        self.timeout = t; self.s.settimeout(t)

    def gettimeout(self): return self.timeout
    def setsockopt(self, *a, **k): return
    def fileno(self): return self.s.fileno()

    def close(self):
        self.closed = True; self._closed = True
        try: self._send_frame(0x8, b"\x03\xe8")
        except Exception: pass
        try: self.s.close()
        except Exception: pass


def parse_proxy(p):
    if not p: return None
    p = p.replace("http://", "").replace("https://", "").rstrip("/")
    cred, _, hp = p.rpartition("@")
    h, _, port = hp.partition(":")
    return h, int(port or 8080), cred


def ws_open(host=HOST, port=PORT, timeout=20):
    px = parse_proxy(PROXY)
    if px:
        ph, pp, cred = px
        raw = socket.create_connection((ph, pp), timeout=timeout)
        req = "CONNECT %s:%d HTTP/1.1\r\nHost: %s:%d\r\n" % (host, port, host, port)
        if cred:
            req += "Proxy-Authorization: Basic %s\r\n" % base64.b64encode(cred.encode()).decode()
        raw.sendall((req + "\r\n").encode())
        buf = b""
        while b"\r\n\r\n" not in buf:
            d = raw.recv(4096)
            if not d: raise RuntimeError("proxy closed")
            buf += d
        if b" 200" not in buf.split(b"\r\n", 1)[0]:
            raise RuntimeError("proxy CONNECT failed")
    else:
        raw = socket.create_connection((host, port), timeout=timeout)
    ctx = ssl.create_default_context()
    if CA and os.path.exists(CA): ctx.load_verify_locations(CA)
    tls = ctx.wrap_socket(raw, server_hostname=host)
    tls.settimeout(timeout)
    key = base64.b64encode(os.urandom(16)).decode()
    tls.sendall((
        "GET / HTTP/1.1\r\nHost: %s\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
        "Sec-WebSocket-Key: %s\r\nSec-WebSocket-Version: 13\r\n"
        "Sec-WebSocket-Protocol: ssh\r\nUser-Agent: %s\r\n\r\n" % (host, key, UA)).encode())
    buf = b""
    while b"\r\n\r\n" not in buf:
        d = tls.recv(4096)
        if not d: raise RuntimeError("tls closed during upgrade")
        buf += d
    head, _, rest = buf.partition(b"\r\n\r\n")
    if b" 101" not in head.split(b"\r\n")[0]:
        raise RuntimeError("upgrade failed: " + head[:200].decode("latin-1"))
    return WebSocketSocket(tls, rest), head.decode("latin-1")


if __name__ == "__main__":
    ws, hdrs = ws_open()
    t = paramiko.Transport(ws)
    t.use_compression(False)
    t.start_client(timeout=25)
    hk = t.get_remote_server_key()
    fp = base64.b64encode(hashlib.sha256(hk.asbytes()).digest()).decode().rstrip("=")
    out = {"remote_version": t.remote_version, "host_key_type": hk.get_name(),
           "bits": hk.get_bits(), "sha256_fingerprint": "SHA256:" + fp,
           "md5_hex": hashlib.md5(hk.asbytes()).hexdigest(),
           "cipher": getattr(t, "local_cipher", None), "mac": getattr(t, "local_mac", None)}
    try:
        t.auth_none("probe")
    except paramiko.BadAuthenticationType as e:
        out["auth_methods"] = list(e.allowed_types)
    t.close(); ws.close()
    print(json.dumps(out, indent=2))