# HDPay 系 H5 Client-Auth 匿名账号状态 oracle（加密信封内 /auth/login 与 /AnMjSjfe87/login）

## 0. 漏洞定性
- 类别：info-expose（账号信息泄露），low。非 auth-bypass、非 verti/horiz 越权——未取得任何会话。
- 原理：Client-Auth 的遗留表单登录处理器在**校验口令之前**先判断账号状态并分流返回文案，两种文案对匿名者稳定可区分。

| 输入 | 返回 |
|---|---|
| 手机号存在，但被状态门拦截（锁定 / 未审核 / 停用） | HTTP 500 `{"code":500,"message":"认证失败，请联系网站管理员！"}` |
| 手机号不存在，或状态正常但口令错 | HTTP 500 `{"code":500,"message":"用户名或密码错误！"}` |
| 非 11 位手机号（admin / 邮箱） | HTTP 500 `{"code":500,"message":"登录名格式不正确"}` |

前者与提交的口令**完全无关**（空口令、明文、sha256 前 20 位均同文案），故不是口令 oracle，只是状态 oracle。

## 1. 前置条件
1. 目标 H5 站可达（入口 `/pc.html` → `/index.html`，Vite SPA）。
2. 能复刻本站 `/api` 加密信封（密钥/算法硬编码在前端 bundle，见 kb#39485）：
   - 外层：`POST /api/<随机GUID>`
   - 头：`Content-Type: application/json`、`encrypt-key: base64(RSA_PKCS1v1.5(AESKey))`、`reqid: <uuid>`
   - body：`base64(AES-256-ECB-PKCS7(内层JSON))`
   - 内层 JSON：`{"method":"POST","path":"/<prefix>/login","params":{...},"token":"","uid":""}`
3. 零账号 / 零 Cookie / 零 Token。
4. 执行机若有系统代理，必须 `curl --noproxy '*'` 或 `requests trust_env=False`，否则代理挑战页会造出假 200 假 JSON。

## 2. 请求模板
```http
POST /api/<随机GUID> HTTP/1.1
Host: <HOST>
Content-Type: application/json
encrypt-key: <base64(RSA_PKCS1v1.5(AESKey))>
reqid: <uuid>

<base64(AES-256-ECB-PKCS7({
  "method":"POST",
  "path":"/auth/login",
  "params":{"username":"13888888888","password":"<任意>"},
  "token":"","uid":""
}))>
```
`path` 换成 `/AnMjSjfe87/login` 行为逐字一致（同一套构建里存在两个前缀）。

## 3. 基线/阴性对照（先做）
- 内层 `GET /auth/policy/getVersion` → 200 业务 JSON（证明信封与通道正常）。
- 内层随机 path → 500「请求路径错误请检查」。
- 内层 `GET /auth/login` → 404（该 handler 仅映射 POST）。

## 4. 判定与复测要点
1. 发已存在手机号 + 任意口令 → 「认证失败，请联系网站管理员！」。
2. 同一手机号换 2~3 个不同口令（空 / 明文 / sha256 前 20 位）→ 文案恒定，且与第 1 步相同。
3. 换不存在号码（如 13900000000、随机 137 号段）→ 「用户名或密码错误！」。
4. 两个前缀 `/auth/login` 与 `/AnMjSjfe87/login` 各复测 ≥2 次，结果一致。
5. 交叉佐证：同账号在 Member-Auth `/<ns>/oauth/token` 回「用户已锁定」，不存在账号回「用户名或密码错误」（见 kb#39596）。

## 5. 常见失败原因
- 返回 401/统一 HTML → 通道被代理或边缘挑战页改写，换 `--noproxy '*'` 并用基线复测。
- 「请求路径错误请检查」→ 内层 path 拼错或该命名空间不承载 login。
- 「登录名格式不正确」→ 只接受 11 位手机号，admin/邮箱不会进入状态分支。
- 已知存在账号却回「用户名或密码错误」→ 该账号已审核正常，状态门不触发，别再按枚举报。
- AES/RSA 复刻失败 → 表现为解密后乱码或网关 500 无业务文案；回到 kb#39485 重新取密钥。

## 6. 影响边界（已实测证否的升级路径）
- 口令 oracle 不成立：状态门先于口令校验，已知账号任意口令文案恒定（`/login` 与 `/oauth/token` 均是）。
- 无「活跃账号」第三态：活跃账号与不存在账号同文案，无计时分叉，匿名侧无法识别可登录账号。
- 11 组参数变体（platform=admin|pc|web、loginType、userType、type、channel、scope、soucommand execution validation、system、isAdmin）文案均不变。
- `/auth/register/check/{account}/{type}` 一律「验证码不正确或已失效」，不构成注册 oracle。
- 结论：可武器化为「已注册且被锁定/未审核手机号」的批量枚举，用于凭据复用前筛选与定向社工；未取得 token、会话、管理后台、服务器或数据库权限。

## 7. 无频控实测
连续 16 次请求平均 0.64s/次，无 429、无 WAF 拦截，可脚本化跑号段（仍建议串行、≤2 req/s，只测自控号段）。

## 8. 修复建议
- 登录失败统一通用文案（不区分不存在 / 已锁定 / 未审核 / 口令错误），状态判断挪到口令校验之后统一返回。
- `/login` 与 `/oauth/token` 按 IP / 设备 / 账号做速率限制与失败锁定，加验证码或设备校验。
- 网关层对未认证高频尝试告警封禁；勿在前端 bundle 硬编码 API 私钥与 OAuth client。

## 9. 证据
- task#37 / finding_id=751（verified / confirmed，info-expose，low）。
- 2026-11-19 16:5x–17:0x，ARTEX 执行机直连（--noproxy 等效、浏览器 UA、零 Cookie/零 token），复刻 AES-256-ECB+RSA-PKCS1v1.5 信封后测得上述三态文案；
  已存在账号 13888888888 → 「认证失败，请联系网站管理员！」；13900000000 / 19999999999 / 13800138000 / 19123412080 → 「用户名或密码错误！」；
  同账号在 member 注册接口回「无效账号」（finding 16380）、Member-Auth oauth/token 回「该商户未审核」（finding 15887 / kb#39596），互为佐证。
- 相关条目：kb#39485（信封复刻必备）、kb#39596（同族 Member-Auth 差异化报错）、kb#39510（同族 Swagger 命名空间枚举）。