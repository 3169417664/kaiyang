# BTCC SIT 域名 cryptosit.com 停放判定（负面情报）

## 结论
cryptosit.com 不是 BTCC 在用的 SIT 环境，而是长期挂售的停放域名。所有子域通配到 GoDaddy Afternic 停放页，无可直连源站、无调试/管理端点。

## 判据与实测
- DNS：www/api/bidprice/dkd1/daccess1/kd1/history-quote/app/admin/sit/frontoffice/proxyfo/spotaccess/trade/m/h5 + 随机子域 → 13.248.169.48 / 76.223.54.146（AWS Global Accelerator anycast）
- NS：ns1.dan.com / ns2.dan.com；RDAP registrar GoDaddy.com, LLC，status client delete/renew/transfer/update prohibited
- HTTP：/ → 114B 页面跳 /lander；/lander → 307 https://forsale.godaddy.com/forsale/www.cryptosit.com?utm_source=TDFS_BINNS2，Cookie 域 afternic.com
- TLS：仅 apex/www 有 GoDaddy DV 证书；api.cryptosit.com SNI 被拒（alert 112 unrecognized_name）→ 无其它 vhost
- 历史：Wayback 2018-08 / 2021-11 / 2024-05 均为 GoDaddy/Dan.com 售卖页；Mnemonic 被动 DNS 历史 A 为 Sedo 停放 91.195.240.126 及 AWS 停放机（3.64.163.50 现已是 AWS OpenSearch 端点）
- 调试面：/debug/pprof/*、/metrics、/actuator、/actuator/env、/swagger-ui/index.html、/v3/api-docs 全部同一 114B 停放页；/api/cfg_center 404