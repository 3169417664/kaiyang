结论：hazephoto.hazewang.cn 的邮箱密码登录口不构成账号枚举 oracle（阴性，实测坐实）。

实测（5 发，严格串行 ≥12s，curl -k --noproxy '*' --http1.1 + Chrome131 UA + Origin: https://hazephoto.hazewang.cn，全程零 Cookie / 零 Authorization）：

| step | 请求 | 结果 |
|---|---|---|
| ② | POST {} | 422 / 58B / {"detail":"登录参数格式无效，请检查后重试"} / sha256=e8fdd6f0…7000696 |
| ③ | 自造未注册 hazeoracle7k2m9q4x@fldubai.com + 任意口令 | 401 / 37B / {"detail":"邮箱或密码不正确"} / sha256=b8a4a32e…bd4fb431 |
| ④ | 已注册 hazework97261@fldubai.com + 错口令 | 401 / 37B / 同文案 / 同 sha256 b8a4a32e… |
| ⑤ | 同邮箱 + HzTest!194349 | 401 / 37B / 同 sha256（该口令实际属于另一账号，非本账号） |
| ⑥ | HazeWork97261@FLDUBAI.COM + 错口令 | 401 / 37B / 同 sha256 → 邮箱归一化在位 |

判定依据：③ 与 ④ 的状态码、Content-Length、响应体 sha256、文案四项逐字节全同 → 登录口不编码"邮箱是否存在"，枚举 oracle 不成立。区分度只存在于"缺字段 422 vs 有字段 401"这一层契约，与账号状态无关。

契约细节（前端 chunk 还原 + 实测校正）：
- 请求体只需 {email, password}；无 challenge_id、无 code、无验证码，匿名无需 CSRF token（前端封装 mi() 仅在全局 csrf 非空时加 X-CSRF-Token）。
- 该 handler 位于鉴权拦截器之外：无会话 POST {} 直接进 pydantic 返回 422，而不是 401。
- 但 422 已被压成单条中文总文案，不回吐 loc/type/ctx，无法逆推入参 schema。
- 前端整包零「密码错误」「账号不存在」类差异化文案，失败文案完全依赖后端 detail 下发。
- 成功态：200 / 386B / {"user":{...},"csrf_token":"..."} + Set-Cookie haze_session（HttpOnly/Secure/SameSite=lax/Max-Age=604800）。

失败计数行为：4 次凭据失败全部 401，零 429、零 Retry-After 头、零锁定提示、零图形码要求，响应逐字节同形无计数递增迹象；但 4 发量级不足以判定阈值不存在，只能记"≤4 次失败未触发限速"。

证伪条件：未注册回 401/37B 而已注册回非 37B（或反之）、出现"邮箱不存在"/"账号已注册"差异化文案、或失败若干次后出现 429/锁定 → 本阴性结论推翻。

旁路提示：hazephoto 的其它 auth 端点（otp/reset-password/register）才存在真实存在性 oracle（otp purpose=register 已注册 409/43B vs 未注册 200/103B，见另一条 kb 条目）；登录口这条已排除，不必重复。