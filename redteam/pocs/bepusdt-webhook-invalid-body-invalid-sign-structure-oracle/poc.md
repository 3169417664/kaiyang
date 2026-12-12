# 支付回调 /api/webhooks/bepusdt：零凭据路由判定 + invalid_body / invalid_sign 二值结构 oracle

## 0. 适用面与指纹

- 商户站前端为 Next.js（未知 `/api` 路径返回大体积 HTML 兜底页），支付回调由自研后端接收。
- 上游为 BEpusdt（Go + Gin 的 USDT 收款网关，源码 `v03413/BEpusdt` 可公开获取）。
- 回调路径常见 `/api/webhooks/bepusdt`；**接收端是商户自研，与 BEpusdt 服务端不共享验签代码**，其验签强度必须单独测。
- 本手册只做只读探测与错误码定性，不提交任何可能触发入账的伪造回调。

## 1. 前置条件

- 零账号 / 零 Cookie / 零 Authorization / 零商户密钥。
- 直连：`curl -sk --noproxy '*'`；Python 用 `requests(trust_env=False)` 或 `urllib` 显式关代理。
- 串行 ≥2s，单端点探测控制在几十发以内。

## 2. 步骤 0：先证明是真实 POST 路由（必做）

```bash
H='https://<MERCHANT_HOST>'
curl -sk --noproxy '*' -i -X OPTIONS "$H/api/webhooks/bepusdt" | sed -n '1,8p'
# → HTTP/2 204
# → allow: OPTIONS, POST

curl -sk --noproxy '*' -o /dev/null -w '%{http_code} %{size_download}\n' -X GET "$H/api/webhooks/bepusdt"
curl -sk --noproxy '*' -o /dev/null -w '%{http_code} %{size_download}\n' -X PUT "$H/api/webhooks/bepusdt"
# → 405 0B
```

判据：`204 + allow: OPTIONS, POST` 与 GET/PUT 的 `405` 共同证明这是应用路由，不是 SPA 兜底页。

## 3. 步骤 1：请求体结构分支

```bash
curl -sk --noproxy '*' -X POST -H 'Content-Type: application/json' \
  --data-binary 'not-json' "$H/api/webhooks/bepusdt" \
  -w '\n[%{http_code} %{size_download}B]\n'
# → HTTP 400 / 12B / text/plain;charset=UTF-8
# → invalid_body
```

`invalid_body` = JSON 解析或请求体结构校验失败，尚未进入验签。

## 4. 步骤 2：验签分支（核心 oracle）

```bash
# 4.1 合法 JSON 但缺 signature
curl -sk --noproxy '*' -X POST -H 'Content-Type: application/json' \
  --data-binary '{}' "$H/api/webhooks/bepusdt" -w '\n[%{http_code} %{size_download}B]\n'
# → HTTP 400 / 12B / invalid_sign

# 4.2 结构完整的回调报文（字段集合以本实例观察为准）
curl -sk --noproxy '*' -X POST -H 'Content-Type: application/json' --data-binary '{
  "trade_id":"<TRADE_ID>",
  "order_id":"<ORDER_ID>",
  "amount":115,
  "actual_amount":"17.24",
  "token":"<RECEIVE_ADDRESS>",
  "block_transaction_id":"0xdeadbeef",
  "status":2,
  "signature":null
}' "$H/api/webhooks/bepusdt" -w '\n[%{http_code} %{size_download}B]\n'
# → HTTP 400 / 12B / invalid_sign
```

补充观察：把 `Content-Type` 换成 `application/x-www-form-urlencoded` 重放同一 JSON，仍返回 `invalid_sign`——说明解析层不依赖该 MIME，错误码分支由 body 内容决定。

判读：
- `invalid_body` 与 `invalid_sign` 是两个独立分支，后者说明服务端已按 8 字段集合读取并校验 `signature`。
- 这构成纯黑盒的“是否进入验签”判据，可在不知道密钥的情况下反复比对候选签名，但**本身不等于验签可绕过**。

## 5. 步骤 3：阴性对照（缺这一步会误报）

```bash
curl -sk --noproxy '*' -X POST -H 'Content-Type: application/json' \
  --data-binary '{}' "$H/api/waffo/webhook" \
  -o /dev/null -w '%{http_code} %{size_download} %{content_type}\n'
# → 404 / 12667B / text/html（Next.js 兜底页；体积随构建变化）
```

同时测多条随机 `/api/*` 路径：全部应为 `404 + text/html` 大体积页。若随机路径也返回 `400 invalid_body/invalid_sign`，则说明 400 来自网关或全站兜底，本次结论作废。

## 6. 判据与定级

| 现象 | 含义 |
|---|---|
| OPTIONS 204 + `allow: OPTIONS, POST` | 真实注册的 POST 路由 |
| GET/PUT 405 / 0B | 方法维度闭合 |
| `400 invalid_body`（12B text/plain） | body 解析/结构校验分支 |
| `400 invalid_sign`（12B text/plain） | 已进入验签分支，`signature` 被显式读取 |
| 随机 `/api` 路径 404 + HTML 大页面 | 阴性对照成立，排除 SPA/网关兜底 |

定级边界：
- 本条只证明「端点真实存在 + 错误码二值可分 + 验签分支存在」，属 low。
- **未拿到 200 分支、未完成密钥穷举、未证明密钥为空/默认、未证明可把自制单推成 paid** 之前，不得表述为“验签缺失/可伪造入账”。
- 若后续任一候选 token 算出的签名返回 200 或任何非 `invalid_sign`，再重新定级；若 N 组候选全为 `invalid_sign` 且从不出现 200，应记录为「统一拦截/被墙」而非「密钥未知」。

## 7. 源码对齐（BEpusdt v03413 main）

- `app/utils/utils.go` `EpusdtSign`：`sort.Strings` 升序 → `k=v&` 拼接 → 跳过 `signature` 键 → 值为空整对跳过 → `TrimRight("&")` → **直接串 token（无分隔符）** → 返回小写 hex MD5。
- `app/task/notify/notify.go` `EpNotify`：`amount` 为 float64（JSON 数字），`actual_amount` 为 string（如 "17.24"）——两者类型不一致，是商户自行重算签名时最易错位之处。
- 回调方向：BEpusdt 主动 POST 至商户 `order.NotifyUrl`，请求头 `Content-Type: application/json`、`User-Agent: BEpusdt/<ver>`。商户端 `/api/webhooks/bepusdt` 是自研接收方。
- `app/router/epusdt.go`：仅 `/api/v1/order/*` 挂 `SignVerify`；`/api/v1/pay/{info,notify,methods,update-order}` 与 `GET /pay/checkout/:id` 无签名中间件。

## 8. 失败原因

| 现象 | 原因 |
|---|---|
| 000 / 空 body / TLS 断 | 走了代理，必须 `--noproxy '*'` |
| 所有请求都是 `invalid_body` | `curl -d` 在 PowerShell 下破坏 JSON 引号；改用 `--data-binary` 或 Python requests |
| 返回 404 HTML | 路径写错，或该商户未接 BEpusdt 回调 |
| 随机路径也 400 | 前置网关统一兜底，本判据不适用 |
| 把 `invalid_sign` 当“验签缺失” | 过度解读；必须拿到 200 或订单状态变化才算绕过 |
| 一直 `invalid_sign` | 密钥未知或端点统一拦截，需继续做候选签名矩阵并记录 N 组结果 |

## 9. 影响边界

- 只证明端点存在、路由真实、错误码可区分；不构成本身可绕过验签。
- 实际价值：为后续候选密钥/签名算法比对提供稳定判据；也可用于确认商户确实接入该支付通道。
- 不得据此推断资金可被伪造入账。