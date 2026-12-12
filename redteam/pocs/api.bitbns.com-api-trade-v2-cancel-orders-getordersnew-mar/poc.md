# api.bitbns.com /api/trade/v2/* 缺失 API-key HMAC-SHA512 签名校验

## 一、适用面 / 前置
- 目标主机：`api.bitbns.com`（bitbns 交易所 API，Cloudflare 前置）
- 零账号：伪造任意 32 位十六进制串作 `X-BITBNS-APIKEY` 即可（本例用 32 个 0）
- 不需要 `X-BITBNS-PAYLOAD` / `X-BITBNS-SIGNATURE` 头
- body 以原始字符串解析（JSON 文本即可），但 Content-Type 用 `application/x-www-form-urlencoded`
- **必须直连**：`curl --noproxy '*'` 或 `requests(trust_env=False)`。平台 mitmproxy 对 `bitbns.com` 的 CONNECT 恒 502，走代理必得假阴性
- 串行间隔 ≥1.7s，避开 Cloudflare / X-RateLimit

## 二、v2 挂载表的方法面
官方 SDK `nb_index.js` 中 `baseURL2 = "https://api.bitbns.com/api/trade/v2"`，调用点仅四类：
```
POST /api/trade/v2/orders
POST /api/trade/v2/getordersnew
POST /api/trade/v2/cancel
POST /api/trade/v2/marginOrders
```
v2 与 v1 是两个独立挂载表，**404 形态不同，可直接分辨**：
- v2 未知方法 → HTTP 404 / 169B `Cannot POST /api/trade/v2/<name>`（Express 默认错误页）
- v1 未知方法 → HTTP 404 / 72B `{"data":null,"status":0,"error":"Invalid Query or TimeOut!!","code":400}`

## 三、判据（三步，缺一不可）

### 1) 阳性对照：先证明签名链本身有效
用自有真 key 与正确 HMAC-SHA512 打 v1：
```
POST https://api.bitbns.com/api/trade/v1/getApiUsageStatus/USAGE
X-BITBNS-APIKEY: <真实 key>
X-BITBNS-PAYLOAD: <base64({"symbol":"/getApiUsageStatus/USAGE","timeStamp_nonce":"<ms>","body":"{}"})>
X-BITBNS-SIGNATURE: <HMAC-SHA512(payload, apiSecret)>
body: {}
→ 200 {"readLimit":500,"writeLimit":...,...}
```
若这一步就失败，先解决 key/签名/时间戳，不要往下判 v2。

### 2) 主判据：伪造凭据与合法签名响应**逐字节相同**
```bash
API=https://api.bitbns.com
FAKE=00000000000000000000000000000000

# A1 伪造凭据（无 PAYLOAD / 无 SIGNATURE）
curl -sS --noproxy '*' -X POST "$API/api/trade/v2/cancel" \
  -H "X-BITBNS-APIKEY: $FAKE" \
  -H 'Accept: application/json' \
  -H 'content-type: application/x-www-form-urlencoded' \
  --data '{"symbol":"ALL"}' -o a1.body -D a1.hdr
md5sum a1.body
# 期望：200 / 42B  {"msg":"Entry Id Not Present","status":-1}
#       md5 = b9a5a593de02fd1136a59868229c4c04

# A2 合法签名（真 key + HMAC-SHA512，除鉴权头外请求完全相同）
#   → 200 / 42B，md5 必须与 A1 完全一致  ⇒ v2 未校验签名
```

补全字段复测（排除「缺字段导致误判」）：
```bash
--data '{"entry_id":0,"coin":0,"symbol":"ALL"}'
# A3 伪造 → 200 / 48B {"msg":"Invalid Request","status":-1,"code":400}
# A4 合法 → 200 / 48B，与 A3 逐字节相同
```

同法可打 `/api/trade/v2/orders`：
```bash
--data '{"symbol":"BTC","side":"buy","page":0}'
# 伪造 / 合法 均 200 / 48B Invalid Request，逐字节相同
```

### 3) 阴性对照：证明不是「全站都不校验」
```bash
curl -sS --noproxy '*' -X POST "$API/api/trade/v1/getServerTime" \
  -H "X-BITBNS-APIKEY: $FAKE" \
  -H 'content-type: application/x-www-form-urlencoded' --data '{}'
# 期望：403 / 61B {"data":null,"status":0,"error":"invalid api key","code":401}
```
v1 拒绝、v2 放行 ⇒ 缺失在 v2 挂载表自身，不是全局默认行为。

## 四、结论与边界（不要夸大）
- 证明的是**网关层签名鉴权缺失**：伪造凭据无法被与合法凭据区分，请求被受理到业务参数校验层
- **不等于**已取得跨账号读写能力：本次全部请求停在「Invalid Request / Entry Id Not Present」（entry_id=0、coin=0、无金额、无真实对象），未取到任何订单数据、未取消任何订单、未成交
- 真实数据面仍需真实 entry_id / 完整下单字段；`createNewPGOrder` 等不在 v2 挂载表内（打过去是 Express 404）

## 五、失败时的常见原因
| 现象 | 原因 |
|---|---|
| curl 502 / 000 / TLS EOF | 走了平台 mitmproxy，必须 `--noproxy '*'` |
| v2 返回 404 `Cannot POST ...` | 方法名不在挂载表（只有 orders/getordersnew/cancel/marginOrders） |
| 合法签名请求也 403 | key 失效 / PAYLOAD 里 symbol 前缀与路径不符 / nonce 过期 |
| v1 返回 `Invalid Query or TimeOut!!` | 打到了 v1 但参数或时间戳不合法，**不是**鉴权结论 |
| 两组响应只是长度相同但 md5 不同 | 未构成结论，需继续补齐字段排除参数层差异 |

## 六、参考源码定位（官方 SDK nb_index.js）
- `19`: `baseURL2="https://api.bitbns.com/api/trade/v2"`
- `377 / 387 / 397 / 611-673`: `makePostRequest2` 调用点（orders / cancel / getordersnew / marginOrders）