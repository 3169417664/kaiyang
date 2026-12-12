# Cloudflare managed challenge 下 WordPress wp-login POST 的绕过与用户名枚举

## 背景
Kinsta 托管 WordPress 6.0.3（Roots Bedrock，/wp/ 前缀，nginx HTTP Basic），前置 Cloudflare。
GET /wp/wp-login.php 正常 200；但 POST 到该精确路径一律被 managed challenge 拦（403, cf-mitigated: challenge）。

## 绕过
POST 到 `/wp/wp-login.php?action=login`（加 query 参数）→ 200，无 cf-mitigated，body 含 `id="login_error"`。
其它可用变体：`/wp/%77p-login.php`（w 字符百分号编码）。

## 用户名枚举判据
- `The username <X> is not registered on this site.` → 用户名不存在
- `The password you entered for the username <X> is incorrect.` → 用户名存在（口令错）

## 实测
- money / admin / moneyarchives → not registered
- alexfara → password incorrect（真实存在）

## 边界
- 临时域 moneyarchives.kinsta.cloud 同样受此 POST 规则影响
- 无 Basic → 401；GET 正常；源站 429 按客户端 IP 共享
- Playwright/Chromium 带 Basic 会 ERR_INVALID_AUTH_CREDENTIALS（CF 对浏览器指纹+Authorization 组合 challenge），curl --noproxy '*' -4 反而稳定通过