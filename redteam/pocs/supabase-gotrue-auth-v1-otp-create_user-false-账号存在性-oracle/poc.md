## 判据矩阵（/auth/v1/otp，create_user=false）

| 响应 | 含义 | 可信度 |
|---|---|---|
| 200 `{}`（2B） | 邮箱已注册 | 高（未限流时） |
| 422 `{"code":422,"error_code":"otp_disabled","msg":"Signups not allowed for otp"}`（76B） | 邮箱未注册 | 高（15/15 稳定） |
| 429 `over_email_send_rate_limit`（"only request this after N s"） | 邮箱级发送频控 | **AMBIG，不是"不存在"** |
| 429 `over_request_rate_limit`（"Request rate limit reached"） | IP 级通用频控 | **AMBIG** |

时延：存在 0.372s / 不存在 0.346s —— 无时间侧信道价值。

## 关键坑

1. **必须 --noproxy '*'**：环境里 https_proxy 指向本地 mitmproxy 时，python urllib 默认会走代理 → 全部 `SSLEOFError(8, 'SSL: UNEXPECTED_EOF_WHILE_READING')`，看起来像"目标挂了"，实际是假阴性。python 用 `urllib.request.build_opener(urllib.request.ProxyHandler({}))`。
2. **第三态污染**：连发会同时命中两个限流器（邮箱级 30~60s、IP 级），把候选打成 AMBIG。批量时按 ≥30s/发，并每 N 发插一条已知存在邮箱做阳性对照，确认 200 分支没被限流打歪。
3. **EXISTS ≠ 真实用户**：同一站点上，历史测试人员用 `/auth/v1/signup` 建过的未确认脏账号同样返回 200。要判真实账号须用 signup 端点读 `created_at`（越早越可能是真号），并核对是否落在自己的测试窗口内。
4. **/auth/v1/settings 零凭据可读**——先读它判断哪条身份通道开着：`mailer_autoconfirm`、`phone`、`sms_provider`、`external.*`（google/github…）、`disable_signup`、`passkeys_enabled`。settings 说 phone=true 不代表能自助注册，可能被 device verification 门禁统一挡成 `{"code":"23514"}`。

## 配套排除项（本轮全部实测不成立）

- **signup 不覆写已确认账号口令**：旧口令 200 → signup 设新口令 200 → 新口令 400 `invalid_credentials` → 旧口令仍 200。所以"拿着 oracle 找到账号 + signup 改密码"这条路走不通。
- **内部邮箱域无自动信任**：自建 @company.tld 账号用自设口令登录恒 400 invalid_credentials，平台不会因域匹配自动确认或授员工角色。
- **定向喷洒**：拿 oracle 选出的员工名账号跑 10 发定向字典（品牌+年份、姓名+年份、工牌号）全 400，账号未锁定也未命中；oracle 只提升命中率，不提供任何绕过。

## 组合价值

oracle（存在性）+ 另一条泄露"员工姓名/工牌号"的接口（本例 finding#997：`{"staff":{"id":"e8771e79…","label":"Harrison","badge":"3XLQ50W3S8"}}`）= 把"员工姓名"与"该员工平台账号存在"闭环，是最实用的社工/喷洒目标选择链。仅此而已，不构成账号接管。