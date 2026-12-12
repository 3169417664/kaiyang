#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
p2pb2b WebSocket token_web_socket 登出后不吊销 -> 长期/并发重放读余额与订单

依赖: pip install websocket-client
用法:
    python3 p2pb2b_ws_token_replay.py <TOKEN_WEB_SOCKET>
    python3 p2pb2b_ws_token_replay.py <TOKEN_A> <TOKEN_B> <TOKEN_C>   # 并发/轮换补测

前置（token 来源）:
    POST https://p2pb2b.com/v2/login   (JSON email/password/geetest_*)
      -> {"response":{"token_web_socket":"<TOKEN>", ...},"status":201}

判据:
    1) 未认证对照: balance.query -> {"error":{"code":6,"message":"require authentication"}}
    2) server.auth -> {"error":null,"result":{"status":"success"}}
    3) asset.query / order.query_all_markets 返回本人数据
    4) POST /logout 后 GET /v2/user/info -> {"LOGINED":false}
       同一 token 仍能过 2)+3)          => 登出不吊销
    5) 3 个不同登录签发的 token 并发 auth 全 success => 不轮换/不回收
"""
import json
import ssl
import sys
import threading

import websocket  # websocket-client

WS_URL = "wss://ws.p2pb2b.com/ws"
ORIGIN = "https://p2pb2b.com"
TIMEOUT = 25


def _connect():
    return websocket.create_connection(
        WS_URL,
        origin=ORIGIN,
        timeout=TIMEOUT,
        sslopt={"cert_reqs": ssl.CERT_NONE},
    )


def call(ws, msg_id, method, params):
    ws.send(json.dumps({"id": msg_id, "method": method, "params": params}))
    while True:
        raw = ws.recv()
        msg = json.loads(raw)
        if msg.get("id") == msg_id:
            return msg


def probe(token, label=""):
    """认证 + 读私有频道。返回 dict 结果。"""
    ws = _connect()
    try:
        auth = call(ws, 2, "server.auth", [token, "web"])
        ok = bool(auth.get("result") and auth["result"].get("status") == "success")
        asset = call(ws, 3, "asset.query", [])
        orders = call(ws, 4, "order.query_all_markets", [0, 10])
        result = asset.get("result")
        n_cur = len(result) if isinstance(result, dict) else result
        print("[%-10s] auth=%s asset.query currencies=%s orders=%s"
              % (label, "SUCCESS" if ok else "FAIL", n_cur, orders.get("result")))
        return {"auth": ok, "asset": asset, "orders": orders}
    finally:
        ws.close()


def unauthenticated_control():
    """阴性对照：不带 token 直接读私有数据应被拒。"""
    ws = _connect()
    try:
        r = call(ws, 1, "balance.query", [])
        print("[control   ] balance.query ->", r)
        return r
    finally:
        ws.close()


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        sys.exit(1)
    tokens = sys.argv[1:]

    unauthenticated_control()

    # 单 token: 顺序验证（登出前 / 登出后各跑一次 probe 即可完成判据 2~4）
    if len(tokens) == 1:
        probe(tokens[0], "token")
        return

    # 多 token: 并发验证"不轮换、不回收"
    results = {}
    threads = []

    def worker(idx, tok):
        results[idx] = probe(tok, "token#%d" % idx)

    for i, tok in enumerate(tokens):
        t = threading.Thread(target=worker, args=(i, tok))
        threads.append(t)
        t.start()
    for t in threads:
        t.join()

    all_ok = all(v["auth"] for v in results.values())
    print("concurrent auth all success:", all_ok)


if __name__ == "__main__":
    main()


# ---------------------------------------------------------------------------
# 配套 HTTP 侧（登出确实生效的证明），curl:
#
#   H='https://p2pb2b.com'
#   # 1) 登出前基线：LOGINED:true，同时取 CSRF
#   curl -sS --noproxy '*' -b cookie.txt -c cookie.txt "$H/v2/user/info" -H 'Accept: application/json'
#   #    响应里的 _token 即 X-CSRF-TOKEN
#   # 2) 销毁会话
#   curl -sS --noproxy '*' -b cookie.txt -c cookie.txt -X POST "$H/logout" \
#        -H 'Accept: application/json' -H "X-CSRF-TOKEN: <_token>" -d ''
#   #    -> {"response":[],"status":204}
#   # 3) 复核：LOGINED:false（把登出前 Cookie 放到新 context 再打一遍也应 false）
#   # 4) 回到本脚本用同一 token 再 probe -> success 即"登出不吊销 token_web_socket"
# ---------------------------------------------------------------------------