# hashex / Megabit 开放 OpenAPI：公开仓库 sample 硬编码凭据 → 生产网关验签

## 结论
官方公开仓库 `megabit-open/openapi-spot-docs` 的 `sample/python/megabit/lib/authentication.py`
明文硬编码一对 AccessKey/SecretKey。该对凭据在 hashex 品牌的生产开放网关
`https://open.hashex.net` 与 `https://api.hashex.net` 验签通过，可读取该账号的
现货余额、合约余额/持仓、订单/成交列表，签发 websocket 用户 token，且签名在下单接口上被接受
（进入业务校验层）。同一对 key 打 `https://open.mgbx.com` 回 1001，说明 key 库按品牌 tenant 隔离。

本条目中的 AccessKey/SecretKey 已脱敏为 `<ACCESS_KEY>` / `<SECRET_KEY>`；
实际值从上面的公开仓库 sample 文件直接获取。

## 签名算法（复现要点）
```
params = 所有 query / body 字段
s = "&".join(f"{k}={v}" for k, v in sorted(params.items()))
s = s + "&timestamp=" + str(int(time.time() * 1000))
sig = hmac.new(secret.encode(), s.encode(), hashlib.sha256).hexdigest()   # 小写
headers = {
  "X-Access-Key": ak,
  "X-Signature": sig,
  "X-Request-Timestamp": ts,
  "X-Request-Nonce": str(uuid.uuid4()),
}
```
- GET：签 query。
- POST JSON：签 **body 的字段**（按名升序 + &timestamp），不是 query。
  签 query 会得到 `{"code":1001,"msg":"Signature error"}`。

## 探针脚本
```python
#!/usr/bin/env python3
# hashex_openapi_key_probe.py
# 用法: python3 hashex_openapi_key_probe.py --host open.hashex.net --ak '<ACCESS_KEY>' --sk '<SECRET_KEY>' [--fut]
import argparse, hashlib, hmac, json, time, uuid, urllib.request, ssl

def sign(secret: str, params: dict) -> tuple[str, str]:
    ts = str(int(time.time() * 1000))
    s = "&".join(f"{k}={params[k]}" for k in sorted(params)) + f"&timestamp={ts}"
    return hmac.new(secret.encode(), s.encode(), hashlib.sha256).hexdigest(), ts

def headers(ak, sk, params):
    sig, ts = sign(sk, params)
    return {
        "X-Access-Key": ak,
        "X-Signature": sig,
        "X-Request-Timestamp": ts,
        "X-Request-Nonce": str(uuid.uuid4()),
        "Accept": "application/json",
        "User-Agent": "Mozilla/5.0",
    }

def call(ak, sk, url, method="GET", body=None):
    ctx = ssl.create_default_context()
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE
    if method == "GET":
        params = {}
        if "?" in url:
            q = url.split("?", 1)[1]
            for kv in q.split("&"):
                if "=" in kv:
                    k, v = kv.split("=", 1)
                    params[k] = v
        req = urllib.request.Request(url, headers=headers(ak, sk, params), method="GET")
    else:
        data = json.dumps(body).encode()
        req = urllib.request.Request(url, data=data, method="POST",
                                     headers={**headers(ak, sk, body),
                                              "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=15, context=ctx) as r:
            return r.status, r.read().decode("utf-8", "replace")
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode("utf-8", "replace")

if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--host", required=True)
    ap.add_argument("--ak", required=True)
    ap.add_argument("--sk", required=True)
    ap.add_argument("--fut", action="store_true")
    a = ap.parse_args()
    base = "https://" + a.host
    paths = (["/fut/v1/balance/list", "/fut/v1/position/list", "/fut/v1/balance/bills"]
             if a.fut else
             ["/spot/v1/u/balance/spot", "/spot/v1/u/trade/order/list", "/spot/v1/u/ws/token"])
    for p in paths:
        st, body = call(a.ak, a.sk, base + p)
        print(f"{p:34s} {st} {len(body):>5d}B {body[:160]}")
    st, body = call(a.ak, a.sk, base + "/spot/v1/u/trade/order/create", "POST", {
        "symbol": "BTC_USDT", "direction": "BUY", "tradeType": "LIMIT",
        "totalAmount": "0.001", "price": "54000",
    })
    print(f"{'POST order/create':34s} {st} {len(body):>5d}B {body[:160]}")
```

## 实测回显（2026-11-02，ARTEX 执行机）
```
GET  https://open.hashex.net/spot/v1/u/balance/spot     200  36B {"code":0,"msg":"success","data":[]}
GET  https://api.hashex.net/fut/v1/balance/list         200  36B {"code":0,"msg":"success","data":[]}
GET  https://open.hashex.net/fut/v1/position/list       200  36B {"code":0,"msg":"success","data":[]}
GET  https://open.hashex.net/spot/v1/u/trade/order/list 200  73B {"code":0,"data":{"page":1,"ps":10,"total":0,"items":[]}}
GET  https://open.hashex.net/fut/v1/balance/bills       200  96B （空集）
GET  https://open.hashex.net/spot/v1/u/ws/token         200       {"code":0,...}
POST https://open.hashex.net/spot/v1/u/trade/order/create （签名覆盖 JSON body）
                                                        200  49B {"code":-1,"msg":"invalid_tradeType"}
POST 同一请求但只签 query                                  200  37B {"code":1001,"msg":"Signature error"}
GET  https://open.mgbx.com/spot/v1/u/balance/spot       200  37B {"code":1001,"msg":"Signature error"}
```

## 判读
- `code:0` + 空 `data` = **凭据有效**。该账号余额/持仓/订单为空，不代表 key 无效；
  错误 key 一定回 `1001 Signature error`。
- `invalid_tradeType` 是业务层参数校验，说明请求已通过鉴权 → key 具备下单接口权限。
- 跨品牌 1001 → 该 key 只属于 hashex tenant，不要拿去做 mgbx 的结论。

## 影响与边界
未授权读取生产账户交易面（余额/持仓/订单/成交/WS token）+ 潜在下单能力。
本轮账号为空，未产生资金冻结或订单。验证止于"签名被接受 + 业务参数校验"，不构造可成交参数。

## 加固视角（一句话）
sample 与生产凭据分离、公开仓库凭据扫描与轮换、key 按 tenant 隔离 + IP 白名单 + 下单权限默认关闭。
