#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Toobit 开放 API —— listenKey / userDataStream 族 4 个写端点的权限位缺失验证
入口: PUT/DELETE https://api.toobit.com/api/v1/listenKey
      PUT/DELETE https://api.toobit.com/api/v1/userDataStream
口径: v1 签名（业务参数全在 query，timestamp 最后，signature=HMAC-SHA256(query_string)）
用法:
  export TOOBIT_KEY=... TOOBIT_SECRET=...
  python toobit_api_v1_listenkey_perm_gap.py          # 基线 + 4 写 + 缺参对照
  python toobit_api_v1_listenkey_perm_gap.py --full   # 额外 GET 对照 / 404 对照
注意: listenKey 一律用固定的假值，不要用真实同侪的 key；请求间隔 >= 3s。
"""
import os, sys, time, hmac, hashlib, json, urllib.request, urllib.parse, urllib.error

HOST   = "https://api.toobit.com"
KEY    = os.environ.get("TOOBIT_KEY", "")
SECRET = os.environ.get("TOOBIT_SECRET", "").encode()
FAKE   = "qa24162fake000000"          # 必定不存在的 listenKey，用于证明不限归属
SLEEP  = 3.4                           # 请求间隔，避免触发风控


def sign(qs: str) -> str:
    return hmac.new(SECRET, qs.encode(), hashlib.sha256).hexdigest()


def build(path: str, params: dict) -> str:
    """业务参数保持顺序拼接，timestamp 恒排最后，signature 追加末尾。"""
    ts = str(int(time.time() * 1000))
    items = [(k, str(v)) for k, v in params.items()] + [("timestamp", ts)]
    qs = urllib.parse.urlencode(items)
    return f"{path}?{qs}&signature={sign(qs)}"


def call(method: str, path: str, params=None):
    url = build(path, params or {})
    req = urllib.request.Request(HOST + url, method=method)
    req.add_header("X-BB-APIKEY", KEY)
    req.add_header("User-Agent", "curl/8.5.0")
    try:
        with urllib.request.urlopen(req, timeout=20) as r:
            return r.status, r.read().decode("utf-8", "replace")
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode("utf-8", "replace")
    finally:
        time.sleep(SLEEP)


def main():
    if not KEY or not SECRET:
        sys.exit("need TOOBIT_KEY / TOOBIT_SECRET")

    # ---- 0) 权限基线：Key 必须确实是只读 ----
    st, body = call("GET", "/api/v2/user/query-api", {"recvWindow": 5000})
    print(f"[baseline] GET /api/v2/user/query-api -> {st}\n{body}\n")
    if st != 200:
        print("[!] 基线不过：Key / IP 白名单 / 签名有问题，先修这里"); return
    perms = (json.loads(body).get("data") or {}).get("permissions") or {}
    modes = {k: (v or {}).get("accessMode") for k, v in perms.items() if isinstance(v, dict)}
    print(f"[baseline] accessMode = {modes}")
    if any(m != "READ_ONLY" for m in modes.values()):
        print("[!] 该 Key 不是纯只读，结论不可信（会出现误报）")

    # ---- 1) 4 个写端点：只读 Key + 不存在 listenKey 是否被接受 ----
    hits = 0
    for method, path in [("PUT",    "/api/v1/listenKey"),
                         ("PUT",    "/api/v1/userDataStream"),
                         ("DELETE", "/api/v1/listenKey"),
                         ("DELETE", "/api/v1/userDataStream")]:
        st, body = call(method, path, {"listenKey": FAKE})
        ok = (st == 200 and body.strip() in ("{}", ""))
        hits += ok
        print(f"[hit] {method:6s} {path}?listenKey={FAKE} -> {st} body={body!r} {'<= 权限位缺失' if ok else ''}")

    print(f"\n[+] 4 个写调用中被接受数 = {hits}/4")

    # ---- 2) 排除兜底路由：缺参 -> 应回 -1004 参数校验 ----
    st, body = call("PUT", "/api/v1/listenKey", {})
    print(f"[ctrl-missing] PUT /api/v1/listenKey (无 listenKey) -> {st} {body}")
    print("[+] -1004 Missing required parameter = 真实处理器且参数校验在位" if "-1004" in body
          else "[?] 未见 -1004，注意甄别")

    if "--full" not in sys.argv:
        print("\n结论: 基线只读 + 写调用 200{} + 缺参 400/-1004 => 具备权限位缺失证据")
        return

    # ---- 3) 同族 GET 不返回 200（排除路由层统一响应）----
    st, body = call("GET", "/api/v1/listenKey", {"listenKey": FAKE})
    print(f"[ctrl-get] GET /api/v1/listenKey?listenKey={FAKE} -> {st} {body}")

    # ---- 4) 随机路径 404（排除全站 catch-all 200）----
    st, body = call("POST", "/api/v1/qa24162notexist", {"x": "1"})
    print(f"[ctrl-404] POST /api/v1/qa24162notexist -> {st} {body[:80]!r}")

    # ---- 5) 正对照：真实写端点仍受权限位约束（如需，按站点文档换端点）----
    st, body = call("POST", "/api/v1/spot/orderTest",
                    {"symbol": "BTCUSDT", "side": "BUY", "type": "LIMIT",
                     "quantity": "0.00001", "price": "1"})
    print(f"[ctrl-write] POST /api/v1/spot/orderTest -> {st} {body}")


if __name__ == "__main__":
    main()
