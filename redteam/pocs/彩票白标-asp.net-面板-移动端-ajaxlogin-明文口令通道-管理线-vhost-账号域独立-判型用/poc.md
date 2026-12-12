# 白标彩票系统登录面判型（mm555 / bmw 同族）

## 回包分档（唯一可靠 oracle）
| 字节 | 语义 |
|---|---|
| 39 | 「登入的IP无效!」= 被账号级 IP 白名单挡 |
| 40 | 「登陆过于频繁!」= 账号级 30次/60s 节流 |
| 43~54（Key:07） | 「请输入MFA验证码!」= 口令已正确，卡 TOTP |
| 49 | 「用户名或密码不正确!」= 已穿透白名单到口令层 |
| 55（Key:08） | 「MFA验证码不正确!!」= 口令正确、TOTP 不同步 |
| State:1 | 登录成功 |

关键：**49B 对账号存在性不敏感**（不存在的名字也 49B），唯一成功判据是 State:1。

## 两条独立结论
1. `/Mobile/Member/AjaxLogin` 与桌面 `/Member/AjaxLogin` 是等价真通道，但移动端吃**明文 password**，省掉 RSA 步骤，适合做快速判型（RSA 只在桌面线需要，pubkey 在 /Member/Login 的 textarea#pubkey）。
2. 会员 vhost 与管理 vhost **账号域独立**：会员线已确认口令正确的账号，拿到管理 vhost 上 + 正确 TOTP 仍是 49B。所以「会员登进去 ≠ 管理后台可用」，root 必须另找管理端口令。

## 必要前置
- 出口：源站有地区白名单，US 出口全 403（10949B 自带 #ipAddress/#regionName 的自渲染页），必须 region-TW/JP 类出口。
- 直连源站 IP + Host 头绕 CF managed challenge（域名直连 403/5396B _cf_chl_opt）。
- 每发换 sid（首个 sid 常常 CONNECT 403）；节流换 sid 无效，只能降速。
- 图码必须同一会话内 /Free/VCode 实取并回传 tokenSID，否则恒 48B 串会话。