# api.ailighthousehub.com POST /api/orders：400 INVALID_INPUT ≠ Turnstile 被摘

## 0. 一句话
`POST /api/orders` 的 handler 内入参校验（先 `device`、后 `idempotencyKey`）**排在 Turnstile 校验之前**执行。
空体 `{}` 只能打到第一道字段校验就返回 400 `INVALID_INPUT`，看不到真正的门。
判 Turnstile 是否还在，**必须**补 `device` + `idempotencyKey` 两个前端自填字段——两者都不构成建单（无 sku / 金额 / 邮箱）。

## 1. 三级阶梯（实测，2026-11-12 22:37Z）

零 Cookie、零 Authorization、零 X-Site-Host、零 X-Site-Assertion、桌面 UA、串行 2.5s：

| 请求体 | 响应 | 到达的校验层 |
|---|---|---|
| `{}` | **400 / 117B** `INVALID_INPUT`「下单设备信息缺失，请刷新页面后重试。」 | 第 1 道：device 必填（×3 发 md5 全同） |
| `{"device":"pc"}` | **400 / 120B** `INVALID_INPUT`「提交标识不正确，请刷新页面后重新下单。」 | 第 2 道：idempotencyKey 必填 |
| `{"device":"pc","idempotencyKey":"<新 UUID>"}` | **403 / 102B** `TURNSTILE_FAILED`「人机验证未通过，请重试。」 | 第 3 道：**Turnstile 真校验**（两个不同 UUID 各 1 发，md5 同 4409df7b2c2206c743949127144b86eb） |

```bash
API=https://api.ailighthousehub.com
UA="$ARTEX_UA"
IDK=$(cat /proc/sys/kernel/random/uuid)

# 阶梯 1
curl -sS -k --noproxy '*' -X POST "$API/api/orders" \
  -H "User-Agent: $UA" -H 'Content-Type: application/json' --data-binary '{}' -w '\n%{http_code} %{size_download}\n'
# 阶梯 2
curl -sS -k --noproxy '*' -X POST "$API/api/orders" \
  -H "User-Agent: $UA" -H 'Content-Type: application/json' --data-binary '{"device":"pc"}' -w '\n%{http_code} %{size_download}\n'
# 阶梯 3 —— 决定性一发
curl -sS -k --noproxy '*' -X POST "$API/api/orders" \
  -H "User-Agent: $UA" -H 'Content-Type: application/json' \
  --data-binary "{\"device\":\"pc\",\"idempotencyKey\":\"$IDK\"}" -w '\n%{http_code} %{size_download}\n'
```

## 2. 配置层同时复核（不要只信运行期）
`GET /api/order-security/config` → 200 / 115B
`{"success":true,"data":{"action":"order_create","ready":true,"required":true,"siteKey":"0x4AAAAAAEVdQynp1IPuJlys"}}`
与 2026-11-12T14:21Z 的记录逐字节一致 ⇒ 配置从未回退成 `required=false`。

## 3. 判据速查（防假阳性）
| 观测 | 正确读法 |
|---|---|
| `{}` → 400 `INVALID_INPUT`「下单设备信息缺失」 | 只证明**站点声明门**不拦，不证明 Turnstile 不拦 |
| `{}` → 401 `SITE_ASSERTION_REQUIRED` | 站点声明门已恢复（当前不复现，属回捡条件） |
| 补 device+idempotencyKey → **403 `TURNSTILE_FAILED`** | Turnstile 完好，建单面仍关闭 |
| 补 device+idempotencyKey → 400 非 TURNSTILE / 2xx | 才是真正命中 |
| `{"device":"pc"}` → 400「提交标识不正确」 | 说明已过第 1 道，第 2 道是幂等键，**不是** Turnstile |

## 4. 影响边界
本条是**负面情报**：Turnstile 未被削弱，无漏洞。价值在于纠正判据——若把阶梯 1 的 400 当命中，会产出假阳性 high finding 并误导后续 worker 去建单。

## 5. 关联（同批中间件链实测，2026-11-12 22:37Z 同一轮）
- `GET /api/orders/YLJ999999999999` → 404 / 89B `ORDER_NOT_FOUND`（gin 通配先查库）
- `POST /api/orders/YLJ999999999999/deliveries/reveal` 空体 → 404 / 89B，与上条 **sha256 完全相同**（7216893118873d5c），仅多 `cache-control: private,no-store` 与 `x-robots-tag: noindex,nofollow,noarchive` ⇒ reveal 仍先查库、未进 token 门
- `POST /api/redeem/verify {"code":"LIGHT-ZZZZ-ZZZZ"}` → 404 / **95B** `REDEEM_CODE_NOT_FOUND`（历史记的是 91B `CONTENT_NOT_FOUND`）⇒ redeem 域错误码与体积同批改过，语义未变