## 现象
对目标 3306 端口（TCP 可达）发起 MySQL 握手，服务端在握手阶段即返回错误包：
```
Host '195.72.188.127' is not allowed to connect to this MySQL server
```
这是 MySQL 的 host ACL（mysql.user 表按来源 IP 授权）白名单限制，**发生在凭据校验之前**，任何用户名/密码组合都到不了认证步骤。

## 判据
- TCP connect 成功 + 握手包后立刻收到 ERROR 1130 包 = host ACL 拒绝（与凭据无关）。
- 区别于 "Access denied for user"（那是 host 允许、密码错误）。

## 结论与替代路线
外网无法对 MySQL 做凭据强度验证/碰撞，只能：
1. 先拿 webshell/RCE 再从服务器本机（127.0.0.1 / localhost 通常在 ACL 内）连 3306；
2. 或找 SSRF/gopher 链路（mysql:// 协议 SSRF）让请求从目标本机发起；
3. 或从站点配置文件（LyLme Spage 为 data/config.php 或 DB lylme_config）读取真实数据库凭据，再等本机访问途径。

## 常见失败原因
- 平台代理出口 IP 被 ban 时，务必 --noproxy / 无代理 opener 直连，否则可能被误判为网络不通；
- ERROR 1130 ≠ 弱口令不存在，别据此下"数据库安全"结论。