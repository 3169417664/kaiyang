#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
SockJS over WebSocket + STOMP 匿名广播 topic 发布/扇出验证
要点（踩过的坑）：
 1) SockJS 客户端 -> 服务器 的每一帧都必须是 JSON 数组字符串：json.dumps([frame])
 2) 服务器 -> 客户端 是 'o' 开帧 + a[...] 包裹的帧
 3) heart-beat 必须自己维持：每 10s 发 ["\n"]（单换行），否则断连
 4) SEND 帧建议带 content-length，值 = UTF-8 body 字节数
 5) 验证必须两个独立会话：A 发、B 收；A 自己收到只是 echo，不算扇出
依赖：pip install websocket-client
"""
import argparse, json, ssl, threading, time, random, string
import websocket


def sockjs_url(host, ip, base, server, name, path_prefix="/"):
    """直连源站 IP 但保留 Host/SNI，绕过边缘层 403。"""
    return f"wss://{host}{base}/{server}/{rand_seg()}/websocket?name={name}"


def rand_seg(n=8):
    return "".join(random.choice(string.ascii_lowercase + string.digits) for _ in range(n))


class Conn:
    def __init__(self, url, host, ip, tag):
        self.tag = tag
        self.url = url
        self.host = host
        self.ip = ip
        self.ws = None
        self.got = []
        self.lock = threading.Lock()

    def connect(self, timeout=15):
        self.ws = websocket.create_connection(
            self.url,
            timeout=timeout,
            host=self.host,          # 强制 SNI / Host 为真实域名
            origin="https://" + self.host.split(".")[-2] + "." + self.host.split(".")[-1],
            sslopt={"cert_reqs": ssl.CERT_NONE, "check_hostname": False},
            header=["User-Agent: Mozilla/5.0"],
        )
        # 等 'o' 开帧
        deadline = time.time() + timeout
        while time.time() < deadline:
            msg = self.ws.recv()
            if msg == "o":
                break
        return self

    def send_frame(self, frame: str):
        self.ws.send(json.dumps([frame]))

    def recv_loop(self, on_frame):
        def _run():
            while True:
                try:
                    raw = self.ws.recv()
                except Exception:
                    return
                if raw in ("h", ""):
                    continue
                on_frame(raw)
        threading.Thread(target=_run, daemon=True).start()

    def heartbeat_loop(self, interval=10):
        def _run():
            while True:
                time.sleep(interval)
                try:
                    self.send_frame("\n")
                except Exception:
                    return
        threading.Thread(target=_run, daemon=True).start()


def connect_stomp(c: Conn, sid: str):
    c.connect()
    c.send_frame(
        "CONNECT\naccept-version:1.1,1.2\nheart-beat:10000,10000\n\n\x00"
    )
    # CONNECTED 会以 a["CONNECTED..."] 到达
    resp = None
    deadline = time.time() + 15
    while time.time() < deadline:
        raw = c.ws.recv()
        if raw.startswith("a"):
            frames = json.loads(raw[1:])
            resp = frames[0] if frames else ""
            break
    c.heartbeat_loop(10)
    return resp


def subscribe(c: Conn, dest: str, sub_id="sub0"):
    c.send_frame(f"SUBSCRIBE\nid:{sub_id}\ndestination:{dest}\n\n\x00")


def send(c: Conn, dest: str, body: str, ctype="application/json"):
    blen = len(body.encode("utf-8"))
    c.send_frame(
        f"SEND\ndestination:{dest}\ncontent-type:{ctype}\ncontent-length:{blen}\n\n{body}\x00"
    )


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--host", required=True, help="真实域名，用于 Host/SNI")
    ap.add_argument("--ip", default=None, help="源站 IP（可选，绕过 CDN 403）")
    ap.add_argument("--base", required=True, help="SockJS base，如 /betting-publisher/ws-broker")
    ap.add_argument("--server", default="111")
    ap.add_argument("--destination", default="/topic/to_all")
    ap.add_argument("--marker", default="ARTEX_FANOUT_9371")
    ap.add_argument("--sid-a", default="0_115262657")
    ap.add_argument("--sid-b", default="0_999888777")
    args = ap.parse_args()

    host_fixed = args.ip or args.host
    url_a = f"wss://{host_fixed}{args.base}/{args.server}/{rand_seg()}/websocket?name={args.sid_a}"
    url_b = f"wss://{host_fixed}{args.base}/{args.server}/{rand_seg()}/websocket?name={args.sid_b}"

    a = Conn(url_a, args.host, host_fixed, "A")
    b = Conn(url_b, args.host, host_fixed, "B")

    ca = connect_stomp(a, args.sid_a)
    print("[A] CONNECTED:", repr(ca)[:240])
    cb = connect_stomp(b, args.sid_b)
    print("[B] CONNECTED:", repr(cb)[:240])

    subscribe(a, args.destination)
    subscribe(b, args.destination)
    print(f"[A][B] SUBSCRIBE {args.destination} sent")
    time.sleep(2)

    def on_a(raw):
        if "ERROR" in raw:
            print("[A] ERROR:", raw[:400])

    def on_b(raw):
        b.got.append(raw)
        print("[B] FRAME:", raw[:600])
        if args.marker in raw:
            print("[B] B_GOT_MARKER=True")

    a.recv_loop(on_a)
    b.recv_loop(on_b)

    body = json.dumps({"type": "MESSAGE", "data": args.marker}, separators=(",", ":"))
    send(a, args.destination, body)
    print("[A] SENT:", body)

    time.sleep(5)
    ok = any(args.marker in x for x in b.got)
    print("RESULT:", "FANOUT CONFIRMED" if ok else "NO FANOUT (see frames above)")


if __name__ == "__main__":
    main()