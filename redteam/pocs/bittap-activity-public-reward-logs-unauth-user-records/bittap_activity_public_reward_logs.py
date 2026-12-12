#!/usr/bin/env python3
# api.bittap.com 活动奖励记录免会话读取
# 前置：能直连 api.bittap.com；签名 key/apikey 从 www.bittap.com 公开前端 wasm 现取（见 kb 910）
#   export BT_SIGN_KEY='<wasm 提取的 production key>'
#   export BT_APIKEY='<X-BT-APIKEY>'
#   export ACTIVITY_CODE='<目标活动码>'
# 依赖：仅标准库
import hashlib, hmac, json, os, random, ssl, string, time
import urllib.error, urllib.request

HOST = "https://api.bittap.com"
KEY = os.environ.get("BT_SIGN_KEY", "").encode()
APIKEY = os.environ.get("BT_APIKEY", "")
ACTIVITY = os.environ.get("ACTIVITY_CODE", "")
UA = "Mozilla/5.0"


def canon(params=None, ts=None, nonce=None):
    # 与 kb 910 一致：排序后的 query 参数 + &timestamp=<ms>&nonce=<nonce>
    # 本请求无 query 参数，canon 仍以 '&' 开头
    s = "&".join(f"{k}={v}" for k, v in sorted((params or {}).items()))
    return (s + "&" if s else "&") + f"timestamp={ts}&nonce={nonce}"


def headers():
    ts = str(int(time.time() * 1000))          # 毫秒
    nonce = "".join(random.choice(string.ascii_letters + string.digits) for _ in range(16))
    sign = hmac.new(KEY, canon(None, ts, nonce).encode(), hashlib.sha256).hexdigest()
    return {
        "X-BT-APIKEY": APIKEY,
        "X-BT-SIGN": sign,
        "X-BT-NONCE": nonce,
        "X-BT-TS": ts,
        "Client-Type": "pc",
        "Content-Type": "application/json",
        "User-Agent": UA,
    }


def post(path, body):
    req = urllib.request.Request(
        HOST + path,
        data=json.dumps(body).encode(),
        headers=headers(),           # 不设 Authorization
        method="POST",
    )
    ctx = ssl._create_unverified_context()
    try:
        with urllib.request.urlopen(req, timeout=20, context=ctx) as r:
            return r.status, r.read().decode("utf-8", "replace")
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode("utf-8", "replace")


def main():
    assert KEY and APIKEY and ACTIVITY, "请先 export BT_SIGN_KEY / BT_APIKEY / ACTIVITY_CODE"
    body = {"activityCode": ACTIVITY, "size": 100, "status": "DONE"}

    # A) public 前缀：应返回 code=0 + 全站记录
    st, txt = post("/activity/public/api/v2/activity/reward/logs", body)
    print("[A] public", st, txt[:1200])
    try:
        d = json.loads(txt)
        recs = (d.get("data") or {}).get("records") or []
        uids = {x.get("userId") for x in recs}
        print(f"[A] code={d.get('code')} total={(d.get('data') or {}).get('total')} records={len(recs)} distinct_userIds={len(uids)}")
        if recs:
            print("[A] sample keys:", sorted(recs[0].keys()))
    except Exception as e:
        print("[A] parse error:", e)

    # B) 去 public 的同路径：应 401 system.unauthorized（阴性对照）
    st, txt = post("/activity/api/v2/activity/reward/logs", body)
    print("[B] non-public", st, txt[:400])


if __name__ == "__main__":
    main()
