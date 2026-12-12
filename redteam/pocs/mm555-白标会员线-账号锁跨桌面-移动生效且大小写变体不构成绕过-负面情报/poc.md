# 结论
- 账号锁（Key:04）是账号级、服务端状态，**桌面 /Member/AjaxLogin 与移动 /Mobile/Member/AjaxLogin 同语义**（78B vs 67B，文案一致），跨控制器生效。
- 账号查找区分大小写：`MP555` → `Key:01`（账号不存在），`mp555` → `Key:04`（锁定）。不存在"大小写/形态解析到同一行但锁键不同"的绕过。
- 锁定判定先于口令校验与 MFA，故已握的 TOTP 种子在锁态下无使用机会。

# 请求口径
```
# 桌面
POST https://216.250.97.6/Member/AjaxLogin  (Host: <vhost>, 忽略证书)
account=<acct>&password=<pw>&code=<4位图码>&mfacode=<totp>
# 移动
POST https://216.250.97.6/Mobile/Member/AjaxLogin
account=<acct>&password=<pw>&code=<4位图码>&mfaCode=<totp>
# 图码：GET /Free/VCode -> ddddocr 识别 4 位
```
# 关键判据
- 200/78B 桌面 Key:04 / 200/67B 移动锁文案 = 账号锁
- 200/60B Key:01 = 账号不存在；Key:03 = 账号存在但口令错
- HTTP 直打源站现会 301 到 HTTPS，务必 HTTPS + Host 钉 vhost

# 坑
- 不要用大写/加空格等变体去"绕锁"：只会落到 Key:01，浪费发数且可能延长锁。
- 管理线失败登录约 5 次会触发主机级 IP 黑名单，共享出口 IP 时慎投。