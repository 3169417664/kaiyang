#!/usr/bin/env python3
# 用途：验证 Ratchet/0.4.4 推送 WS 是否零凭证可用（匿名接入 + 单槽顶号）
# 依赖：pip install PySocks （代理可去掉，DIRECT=True）
import json, os, socket, ssl, base64, time, threading, sys

HOST = "socket-fe.linkcdn.cloud"
PATH = "/wsfev2"
ORIGIN = "https://www.target95.example.com"
UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/203.0.113.145 Safari/537.36"
PROXY = ("203.0.113.153", 3010) # SOCKS5 住宅出口；直连把 PROXY 置 None
PLAYID = os.environ.get("PLAYID", "zz0000zzzz9999") # 伪造值也能通过
USERNAME= os.environ.get("USERNAME", "kdwn9mlomevd")

def tcp:
 if PROXY:
 import socks
 s = socks.socksocket
 s.set_proxy(socks.SOCKS5, *PROXY)
 s.settimeout(15); s.connect((HOST, 443))
 else:
 s = socket.create_connection((HOST, 443), 15)
 ctx = ssl.create_default_context
 return ctx.wrap_socket(s, server_hostname=HOST)

def ws_connect(tag):
 s = tcp
 key = base64.b64encode(os.urandom(16)).decode
 s.sendall((
 f"GET {PATH} HTTP/1.1\r\nHost: {HOST}\r\nUpgrade: websocket\r\n"
 f"Connection: Upgrade\r\nSec-WebSocket-Key: {key}\r\n"
 f"Sec-WebSocket-Version: 13\r\nOrigin: {ORIGIN}\r\nUser-Agent: {UA}\r\n\r\n"
 ).encode)
 buf = b""
 while b"\r\n\r\n" not in buf:
 buf += s.recv(4096)
 head = buf.split(b"\r\n\r\n")[0].decode(errors="replace")
 print(f"[{tag}] - handshake -\n{head}\n")
 assert "101" in head.split("\r\n")[0], "not upgraded (Cloudflare 403? 换出口重试)"
 return s

def send_text(s, obj):
 data = json.dumps(obj).encode if not isinstance(obj, str) else obj.encode
 mask = os.urandom(4)
 n = len(data); hdr = bytearray([0x81])
 if n < 126: hdr.append(0x80 | n)
 elif n < 65536: hdr.append(0x80 | 126); hdr += n.to_bytes(2, "big")
 else: hdr.append(0x80 | 127); hdr += n.to_bytes(8, "big")
 s.sendall(bytes(hdr) + mask + bytes(b ^ mask[i % 4] for i, b in enumerate(data)))

def recv_frame(s, timeout=70):
 s.settimeout(timeout)
 try: h = s.recv(2)
 except (socket.timeout, ssl.SSLError): return "<timeout>"
 if not h: return "<EOF>"
 ln = h[1] & 0x7f
 if ln == 126: ln = int.from_bytes(s.recv(2), "big")
 elif ln == 127: ln = int.from_bytes(s.recv(8), "big")
 p = b""
 while len(p) < ln:
 c = s.recv(ln - len(p))
 if not c: break
 p += c
 return p.decode(errors="replace")

CONNECT = {"type": "connect", "playId": PLAYID, "username": USERNAME, "currency": "IDR"}

# - 1) 匿名建连 + connect（无任何凭证） -
a = ws_connect("A")
send_text(a, CONNECT); print("[A] connect sent (no ack expected)")
time.sleep(18)
send_text(a, {"type": "ping"}); print("[A] ping ->", recv_frame(a, 20))

# - 2) 单槽顶号：同 playId 再建一条 -
b = ws_connect("B")
send_text(b, CONNECT); time.sleep(3)

def beat(s, tag):
 for _ in range(4):
 time.sleep(15)
 try: send_text(s, {"type": "ping"}); print(f"[{tag}] ping ->", recv_frame(s, 20))
 except Exception as e: print(f"[{tag}] dead: {e}"); return
for s, t in ((a, "A"), (b, "B")):
 threading.Thread(target=beat, args=(s, t), daemon=True).start
time.sleep(70)

# 预期：后建连的 B 约 60s 被 TLS EOF 断开，先建连的 A 继续 pong => playId 单槽键控
