# nonkyc 移动客户端通道登录限速实测（**已于 2026-11-19 更正桶键归因**）

> ## ⚠ 更正（finding_id=557 / KB id=39471，task#30 i12923）
> 本条早期结论「锁按真实边缘 IP，换出口 IP 计数重置」**已证否**。
> 同批次实测：429 态下换全新邮箱 + **实测**换出口 IP（ipify 160.20.169.82 colo=GIG loc=BR ↔ 131.226.101.163 colo=MNL loc=PH），
> 以及换邮箱域（example.org），**首发仍 429 code1029 且逐字节同构**。
> 正确结论：桶键 = **App 级 X-API-KEY + 路由** 的全局配额（容量 ≈5，回填 ≈1 次/分钟）。
> 早期「换 IP 重置」的观察实为**时间回填效应**（等十几秒再打就像换了 IP 才重置）。
> 因此本条目**不再作为「该面有按 IP 上限、可放心尝试」的负面情报**使用：
> 该面真实风险是「任何持公开 App Key 的匿名者以 ~5 次/分钟即可耗尽配额，全站移动端登录被 429 code1029 拒绝」。
> 完整复现/判据/修正见 **KB id=39471**（`nonkyc-mobileapi-login-ratelimit-appkey-global-shared-quota-dos`）。

## 仍然有效的实测数据

### 容量（login 路由）
- `POST https://mobileapi.nonkyc.io/api/v2/mobile%2Flogin`（App HMAC 签名）：`401`×5，第 6 次起 `429 code1029`。
- `POST https://mobileapi.nonkyc.io/api/v2/mobile%2Fvalidatelogin`：更早触发（2–3 次量级）。
- 两路由**桶分离**：`login` 锁住时 `validatelogin`（新邮箱、同 App Key）仍 `401 code1002`。
- 429 响应：71B `{"error":{"code":1029,"message":"Too many attempts. Try again later."}}`，
  无 `Retry-After` / `x-ratelimit-*`；回填 ≈1 次/分钟。

### 不参与桶键的变量（均不重置）
- 换全新邮箱、全大写邮箱、换邮箱域 → 仍 429。
- `X-Forwarded-For: 203.0.113.77` / `X-Real-IP` → 仍 429；`CF-Connecting-IP` 被 CF 直接 403 error 1000。
- 换出口 IP（**实测** cf-ray GIG/BR ↔ MNL/PH ↔ TLV）→ 仍 429（推翻了早期「按 IP」结论）。

### 路径编码不能绕开该桶
`/api/v2%2Fmobile%2Flogin`、`/api/v2/mobile%2flogin`、`/API/v2/mobile%2Flogin` 均 `401 code1002`（同一 handler 同一桶）；
裸 `/api/v2/mobile/login` → `403` CF 品牌页 8350B；`/api/v2/mobile%252Flogin` → `404` 空体；前置 `//` → `401` text/plain 14B。

## 三态基线（先立基线再谈限速）
| 档 | 请求 | 响应 |
|---|---|---|
| 有效签名 + 正确形态 | POST /api/v2/mobile%2Fvalidatelogin {email,password:wrong} | 401 application/json 92B code1002 |
| 无签名 | 同上 | 401 text/plain 14B "Not Authorized"（App 签名门禁） |
| 缺 email | 同上 | 400 application/json 89B code1003 "Missing email or password" |
| 字面路径 | POST /api/v2/mobile/validatelogin | 403 CF 品牌页 8346B（%2F 是过 CF /mobile* 规则的必需） |
| appproxy 无 Origin | POST /api/v1/validatelogin | 403 CF 品牌页 8346B |
| appproxy 无签名 + Origin | 同上 | 401 code1002（不校验 App 签名） |
| 应用层 429 vs CF 拦截 | 429 | 71B JSON + origin 侧 CSP/X-Frame-Options/Origin-Agent-Cluster；CF 拦截是 403 + 8KB HTML |

## appproxy.nonkyc.io（旁证，未重测阈值）
`POST /api/v1/validatelogin`（需 `Origin: https://ios.nonkyc.io`，不要求 X-API-KEY 签名）返回与 mobileapi 同构的
`401 92B code1002`；同一已锁 IP 上首发即 `429 code1029`。此现象与「全局共享桶」一致，但**尚未**在换 IP/换邮箱条件下重测，
不要沿用「按 IP 共享」的旧解释。appproxy 的 App-only 门禁只有可伪造的 Origin 头，不要求 App HMAC 签名。

## 备注
- 429 响应没有 `x-ratelimit-*` / `retry-after` 头（appproxy 一次 522 例外：21.04s + `Retry-After: 120`）。
- 若评估「IP 池轮换下的有效尝试速率」：**本通道无效**——换 IP 不重置配额。
- 引用本条目时务必带上「已更正」前提，避免误用为可爆破面。