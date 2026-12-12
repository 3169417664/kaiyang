# 建单响应 notify_url / return_url 的 Host 头污染面：门序测绘 + 阻塞判据（阴性带阻塞，非证否）

## 0. 本条定位

- **先读 kb#27775 §3.3**：建单 201 成功时回显上游 epay 网关完整签名参数（`pid`、`notify_url`、`return_url`、`sign_type=MD5`、真实 `sign`）这条**已成立并已登记**，本条不重复。
- 本条只记录**新增的阴性情报**：想验证「`notify_url`/`return_url` 的 scheme+host 是否随不可信 `Host` / `X-Forwarded-Host` / `X-Forwarded-Proto` 变化」，本轮**没有取到判据**（建单被前置校验与频控挡在 `checkout_url` 生成之前）。
- 判定性质：**阴性带阻塞（没测到），不是「不受影响」（证否）**。不要据此下"Host 头无影响"的结论。

## 1. 前置条件

- 一枚自注册会员会话：`POST /api/recharge/public/account/register`（算术验证码可由响应里的 `question` 直接解出），201 即下发 `Set-Cookie: upgptplus_session=...`。
- `curl --noproxy '*'` 直连源站（该目标经平台抓包代理会 TLS 断开/改写响应）。
- 桌面 Chrome UA；串行，每发间隔 ≥3s。

## 2. 复现 / 门序测绘（顺序即判据，缺一步会误判）

### 2.1 确认会话有效

```http
GET /api/recharge/public/account/me HTTP/1.1
Host: <HOST>
Cookie: upgptplus_session=<MEMBER_SESSION>
```
期望 `200` `{"success":true,"user":{"id":<N>,"role":"member","status":"active",...}}`。

### 2.2 门一：无 access_token → `authorization_too_short`（checkout_url 不生成）

```http
POST /api/recharge/public/payments HTTP/1.1
Host: <HOST>
Cookie: upgptplus_session=<MEMBER_SESSION>
Content-Type: application/json
Origin: https://<HOST>

{"plan_code":"<PLAN_CODE>","provider_code":"epay","payment_method":"alipay","request_id":"<UUID4>"}
```

期望 `400` / 137B `{"success":false,"error":"authorization_too_short","message":"授权内容不完整"}`。

### 2.3 Host 头对照（三发，逐字节比对）

对上面同 body 各加一个头，共三条：基线 / `X-Forwarded-Host: zzprobe.example` / `X-Forwarded-Proto: http`。

判据：
- 三条响应除 `request_id` 外**逐字节同构**（本实例 137B，`error` 均为 `authorization_too_short`）；
- 响应头可见 `x-upgpt-version: 3.30.0`（版本指纹）。
- **结论**：XFH/XFP 未影响任何响应字段，但**同样没有到达 `checkout_url` 生成点** → Host 头污染判据**不成立（未测到）**。

### 2.4 门二：结构合法但资料不全的 access_token → `legacy_session_required`

`PLUS_MONTHLY` 需要可刷新 Session Token 或登录 Cookie 的完整资料，只有邮箱 + AccessToken 的 JSON 不够：

```json
{"plan_code":"PLUS_MONTHLY","provider_code":"epay","payment_method":"alipay","request_id":"<UUID4>",
 "access_token":"{\"user\":{\"email\":\"x@y\",\"name\":\"n\"},\"authProvider\":\"epay\",\"accessToken\":\"eyJ...\",\"expires\":\"2099-01-01T00:00:00.000Z\"}"}
```

期望 `400` / 220B `{"success":false,"error":"legacy_session_required","message":"...只有邮箱和 Access Token 的 JSON 不够..."}`。
在该口径下再打基线 / XFH / XFP 三条 → 全部 `400` / 220B 逐字节同构（仅 `request_id` 不同）→ 依旧未到 `checkout_url`。

### 2.5 门三：频控 → `429`

继续用同 body 建单：
`429` / 121B `{"success":false,"error":"rate_limited","message":"创建支付订单过于频繁，请稍后再试"}`。
进入该窗口后，本观测通道不可继续使用（再打不会产生新判据）。

## 3. 行为漂移（重要，会毁掉复现）

同一 uid、同一 `POST /payments`、同一 body（无 access_token）：
- `T0 = 02:06Z` → **201** 并给出 `checkout_url`（那次是取得签名回显样本的唯一一次）；
- `T1 = 02:17Z` 起 → 稳定 `400 authorization_too_short`。

推断（未复核）：建单前置校验在两次实验之间变严，或与账号已有 pending 单/频控状态相关。
**复现含义**：若你拿不到 201，不要立刻判"接口不可达"，先换新自注册账号 + 新 `request_id` + 空频控窗口重试一次；同时任何 Host 头实验都必须在**能稳定拿到 201 的窗口期内**做，否则对照组全部止于门一/门二，实验无效。

## 4. 附带真实观测（可作为同族站点指纹/存活判据）

| 请求 | 响应 |
|---|---|
| `GET /api/recharge/public/products` | `404` / 123B `{"error":"route_not_found","message":"接口不存在"}` |
| `GET /api/recharge/public/payment-options?plan_code=<PRO_PLAN>` | `200` / 529B `inventory_available=1 online_payment_available=true` |
| `GET /api/recharge/public/payment-options?plan_code=<PLUS_PLAN>` | `200` / 543B `available_count=1` |
| `GET /api/recharge/public/account/me` | `200` / 691B `user.role=member` |

## 5. 后续正确打法（不要重复本轮弯路）

1. 先解决门二：拿到一份能通过 `legacy_session_required` 的完整 `access_token` JSON（含可刷新 Session Token / 登录 Cookie），**在能稳定 201 的窗口期内**再谈 Host 头对照。
2. Host 头实验必须保持其余字段、Cookie、request_id 之外全部不变，且**只比对 `notify_url`/`return_url` 的 scheme+host**，不要混入金额字段（金额本就被忽略，会引入噪声）。
3. 频控窗口内不做任何对照实验，改用只读面（`payment-options` / `account/me`）维持存活观测。
4. 若命中 201 且 `notify_url` 随 `X-Forwarded-Host` 变化 → 才升级为 Host 头污染；否则按"未测到"记录，不要写成"已证否"。

## 6. 失败时的常见原因

- `400 authorization_too_short`：body 缺 `access_token`，或该账号处于漂移后的严格校验态。
- `400 legacy_session_required`：`PLUS_*` 类套餐要求可刷新 Session Token / 登录 Cookie，纯邮箱 + AccessToken JSON 不够。
- `429 rate_limited`：连续建单触发频控，等窗口或换新账号（不要用高频重试硬扛）。
- `000` / TLS EOF / 网关页：走了代理，补 `--noproxy '*'`。
- `x-upgpt-version` 变化：不同构建的门序可能不同，先重跑 §2.2 基线再判断。