# 0.7.0-rc.11 CT 桶的「能不能武器化」二分与两处线上偏差

## 1) 换桶二分（判型第一刀，先做这一步）

桶满态对 `/api/user/login` 逐发单变量，每发间隔 ≥2s，观察是否出现 200：

- **出现 200** ⇒ `c.ClientIP()` 采信客户端转发头（旧代际 0.4.0 / 0.6.0-rc.9 形态，kb#606）⇒ 每发换 XFF 即无限口令验证（medium/high）。
- **全部 429 且 RA 单调递减（相邻差=发送间隔）** ⇒ 键=真实来源 IP（0.7.0-rc.11 形态）⇒ 只能自伤本出口，DoS 定 low。

0.7.0-rc.11 实测 13 种全阴（全部 429/0B，RA 886→857）：
`none` / `X-Forwarded-For: 203.0.113.240` / `X-Forwarded-For: 10.11.12.13` / `X-Forwarded-For: 127.0.0.1` / `X-Forwarded-For: 203.0.113.241, 10.0.0.9` / `Forwarded: for=203.0.113.242` / `X-Real-IP` / `True-Client-IP` / `CF-Connecting-IP` / `X-Client-IP` / `X-Originating-IP` / `X-Remote-Addr` / 小写 `x-forwarded-for`。

跨入口/跨路径同样不换桶（同一条 RA 序列，3033 429/RA=1057 → 6s 后 443 429/RA=1051 → 443+XFF 429/1049）：
`/api/oauth/STATE` 429/1013、`/api%2foauth%2fstate` 429/1011、`?aff=x` 429/1010；`/api/oauth/state/`→301；`/api./oauth/state`→404/112B；`//api/oauth/state`→200/1047B（SPA 兜底，未进 handler）。

> 结论口径：**不要**再把 0.7.0-rc.11 写成「无限口令验证通道」。每出口固定 20 次/1200s。

## 2) 429 的两型必须分开看（否则会把 handler 冷却误判成桶满）

| 观察 | 归属 |
|---|---|
| `429 / Content-Length: 0` + `Retry-After` 头 | CriticalRateLimit 中间件（共享 CT 桶） |
| `429 / 75–76B` 中文业务体「发送过于频繁，请等待 N 秒后再试」，**无** Retry-After | handler 级独立冷却（如 verification 的发信冷却） |
| `429 / 80B` + Retry-After≈1200s，且只对真实存在账号触发 | 别型：username 维度桶（见 kb#731） |

## 3) 线上端点集合已偏离归档源码（必须逐条实测）

- `GET /api/verification` **不在 CT 桶内**：CT 桶满（login 429/RA=661）时它仍 `200/50B {"message":"invalid SMTP account"}`；连打 30 发得 `{200:2, 429:28}`，第 3 发起的 429 是 76B 中文体「…请等待 16 秒后再试」（N 16→8→1，无 Retry-After）。该中文字符串在归档源码 grep 0 命中 ⇒ fork 私有补丁。
- 3 条路由**线上未注册**：`/api/oauth/wechat/bind`（404/116B）、`/api/oauth/email/bind`（404/115B）、`/api/oauth/telegram/bind`（404/118B）。
- 故 0.7.0-rc.11 该实例的 CT 端点集合为 **11 条**：`login`、`register`、`user/reset`、`reset_password`、`oauth/{github,oidc,linuxdo,wechat,telegram/login,state}`。

## 4) 弹药等价性

`GET /api/oauth/state` 线上是 provider 分发器：无 `provider` 参数 → `400 / 52B {"message":"Unknown OAuth provider"}`，**仍然计数**（400 ≠ 免限速）。故它依旧是零成本弹药，只是响应不是 200。

## 5) 实战纪律

填满桶会连带封住**自己**这个出口 20 分钟（login/register/reset/oauth 全 429），后续口令验证/注册须等 CT 窗口释放（按 Retry-After 或 `RA 归零`判定）。做口令验证前先确认自己不在桶里：`GET /api/status` 200 且 login 非 429。