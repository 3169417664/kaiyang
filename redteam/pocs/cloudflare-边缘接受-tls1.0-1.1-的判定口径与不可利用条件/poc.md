# Cloudflare 边缘 TLS1.0/1.1 可握手 = 协议加固项，通常无实际利用路径

## 背景
Cloudflare 默认对区（除非显式设置 Minimum TLS Version）接受 TLS1.0/1.1。扫描器/nuclei 报 "TLS 1.0/1.1 supported" 属常见低危，容易被误当作可利用面反复投入。

## 判定步骤
1. 逐协议握手，记录协商结果（openssl s_client -tls1/-tls1_1/-tls1_2/-tls1_3，注意 -cipher 'DEFAULT@SECLEVEL=0' 才能让 openssl3 发起旧协议）。
2. 强制枚举旧套件：RC4-SHA / DES-CBC3-SHA / NULL / EXP-*；全部 alert 40 即无可降级弱套件。
3. 试 -ssl3：无协商说明 POODLE 不适用。
4. 看响应头 HSTS：`includeSubDomains; preload` + 长 max-age → 浏览器无法被降级。
5. 看密钥交换：ECDHE ⇒ 前向保密、无静态 RSA，ROBOT 不适用。

## 不可利用条件（同时满足即结案）
- 无 SSLv3；无 RC4/3DES/NULL/export；
- 仅 CBC 的 TLS1.0/1.1 套件且现代浏览器默认不协商旧协议；
- HSTS preload 已开启；
- 站点完全在 Cloudflare 边缘终止，源站不可直达。

此时 BEAST 需要主动 MITM + 受害者使用已淘汰浏览器、POODLE 无 SSLv3、ROBOT 无 RSA，均不成立。结论：记一条协议加固 low，建议 Minimum TLS 1.2，不投入利用。