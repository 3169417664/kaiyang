# AEGET/Tebbit /uc/u/verify/code：限流响应与真实邮件投递不一致（邮件轰炸 + 发信判据）

## 结论
`POST /uc/u/verify/code`（form: `username=<任意邮箱>&telCountryCode=86`）在持任一有效 JWT 时，
服务端可返回 `200 / 98B {"code":-1,"msg":"Too many requests. Please try again in one hour or contact support","data":null}`，
而邮件仍真实发出——原始记录中新开 tempmail.lol 信箱 5 秒内收到 7 封来自 `aeget@mail.wlassd.com` 的
`Verification_Code` 邮件（正文含 6 位码），而 HTTP 只发了一次。

由此得到两条可复用事实：
1. **攻击面**：可用平台官方通知域向任意第三方邮箱批量投递验证码邮件（邮件轰炸 / 发件域信誉损害），无需目标邮箱归属关系。
2. **判据**：`Too many requests` 这类响应层限流文案 **不能** 作为「未发码 / 未触发动作」的证据；限流判定与真实调用邮件服务脱钩。

上限：读不到受害者邮箱中的验证码，不构成账号接管、数据读取或服务器权限。

## 前置条件
- 任一有效注册账号 JWT（RS256），例如同产品免码注册链 `/uc/p/register` 或
  `/uc/p/reset/first` → `/uc/p/login/second` 取得的 token。
- 一个可读取的第三方一次性邮箱：`GET https://api.tempmail.lol/generate` 拿 address + token。
- 公共头：`platform: web`、`version: 1.0.0`、`tenantId: <租户，dev=3>`、`Authorization: <JWT>`。

## 复现请求
```
POST /uc/u/verify/code HTTP/1.1
Host: aeget.com
platform: web
version: 1.0.0
tenantId: 3
Authorization: <JWT>
Content-Type: application/x-www-form-urlencoded

username=<victim>@example.com&telCountryCode=86
```
入口可走源站 IP（`https://<ip>` + `Host: aeget.com`）或边缘（`--resolve aeget.com:443:<edge>`）。

回显（限流态）：
```
HTTP/1.1 200 OK
{"code":-1,"msg":"Too many requests. Please try again in one hour or contact support","data":null}   # 98B
```

取信：
```
GET https://api.tempmail.lol/v2/inbox?token=<token>
{"emails":[ ... ]}   # from=aeget@mail.wlassd.com, subject=Verification_Code,
                     # 正文 "The verification code is：<6位>"
```

## 判读矩阵
| 现象 | 解释 |
|---|---|
| 200/98B + 收件箱有信 | 限流文案与真实投递脱钩，漏洞成立（本条目核心） |
| 200/98B + 收件箱 0 封（≥60s 多轮轮询） | 该 JWT 账号小时配额已耗尽，真实短路；换账号，不换 IP/目标邮箱 |
| 98B 且耗时长（~9s） | 更可能真的进入了发信链路 |
| 98B 且耗时 0.1–1.3s | 更可能是前置短路 |
| 不带 Authorization 同样 98B | 文案与会话无关，不能用来判定 token 有效/无效 |
| 换代理出口、换边缘入口仍 98B | 限流键不是客户端 IP |

## 验证记录（2026-11-02）
- 源站直连三个不同收件地址均 200/98B（0.59–1.31s）；边缘入口 200/98B（0.114s）；代理池换出口后仍 200/98B。
- 该轮 tempmail.lol 两信箱各 6×10s 轮询 0 封、mail.tm `totalItems=0`（10 分钟后复查仍 0）→ 判定为配额耗尽短路，
  **原始「1 请求 → 7 封」的放大现象本轮未复现**，不据此认定稳定放大原语。
- 证伪条件：任一 98B 响应后新信箱出现邮件，即「配额耗尽/发信前置拦截」判断不成立，应按「响应与投递脱钩」继续放大验证。

## 关联
- 同接口短信通道任意号码发码（200/38B code:0 判据、judgeToken 可空）：见库内条目 id=522
  `aeget-tebbit-用户中心-uc-u-verify-code-登录态发码不校验-geetest-且按-body`。本条不重复该原语，只补邮箱通道与
  「限流文案不可信」判据。

## 修复要点
1. 限流判定放在真实发信调用之前，命中即不调用邮件服务；
2. `username` 与当前会话账号绑定，禁止向非本人邮箱发码；
3. 按 账号 + 目标邮箱 + 源 IP 三维限流，并核对投递次数与响应状态；
4. 邮件服务调用加幂等键与去重窗口，避免单请求多封 fan-out；
5. 监控同账号短时间向大量不同收件人发送验证码。