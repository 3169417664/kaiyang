# Composer 依赖清单 Web 根未授权暴露（composer.json / composer.lock / vendor/composer/installed.json）

## 原理
PHP 项目用 Composer 管理依赖时，web 根目录常留下三个静态产物：
- composer.json：顶层声明（require 的直接依赖与约束）
- composer.lock：锁定文件（content-hash + 全部包精确版本）
- vendor/composer/installed.json：实际安装清单（packages 数组，逐包精确版本）

它们是纯静态 JSON，nginx/Apache 当普通文件直接吐出、不经过 PHP 解释器，
因此没有任何鉴权/执行逻辑保护，匿名 GET 即读。价值：拿精确版本做 CVE 匹配、
暴露站内隐藏的非 CMS 应用（本例暴露出 WordPress 之外还部署了一个
Ratchet WebSocket PHP 应用及完整依赖树）。清单本身通常不含凭据，属侦察型泄露。

边界：只对「非 .php 静态产物」成立——composer.json / composer.lock /
installed.json 都不是 .php 所以能读；对照的 config.php 会被 PHP 执行，
通常 404 或空白，读不到源码。

## 前置条件
- 目标为 PHP 站点（WordPress/Laravel/自研均可），Composer 依赖装在 web 根 vendor/ 下。
- 匿名访问，无需任何 Cookie/Token。
- 若站点在 CDN（如 Cloudflare）后面且要确认源站行为，走源站直连信道：
  curl -sk --noproxy '*' https://<ORIGIN_IP>/composer.json -H 'Host: <TARGET_DOMAIN>'
  （TLS SNI = 源站 IP 才落到真源站；不要用 --resolve，本机透明代理会按 SNI
  把流量转回 CDN，拿到的是缓存/边缘侧结果）

## 请求与判据（三发 + 一对照）
# 1) 顶层声明：确认部署了什么应用
curl -sk --noproxy '*' -H 'Host: <TARGET_DOMAIN>' https://<ORIGIN_IP>/composer.json
# 命中：HTTP 200 + JSON，如 {"require":{"cboden/ratchet":"^0.4.4"}}（62B）

# 2) 实际安装清单（最值钱）：精确版本树
curl -sk --noproxy '*' -H 'Host: <TARGET_DOMAIN>' https://<ORIGIN_IP>/vendor/composer/installed.json
# 命中：HTTP 200，JSON 含 "packages":[...]，逐包 name+version
# 本例 18 包：cboden/ratchet v0.4.4、ratchet/rfc6455 v0.3.1、react/socket v1.16.0、
#   react/event-loop v1.5.0、react/dns v1.13.0、react/promise v3.2.0、react/stream v1.4.0、
#   react/cache v1.2.0、symfony/http-foundation v6.4.15、symfony/routing v6.4.13、
#   symfony/deprecation-contracts v3.5.0、symfony/polyfill-mbstring v1.31.0、
#   symfony/polyfill-php83 v1.31.0、guzzlehttp/psr7 2.7.0、psr/http-factory 1.1.0、
#   psr/http-message 2.0、ralouphie/getallheaders 3.0.3、evenement/evenement v3.0.2

# 3) 锁文件：印证并扩展版本信息
curl -sk --noproxy '*' -H 'Host: <TARGET_DOMAIN>' https://<ORIGIN_IP>/composer.lock
# 命中：HTTP 200，含 "content-hash":"..." 与全部包版本（本例 46083B）

# 4) 对照组（判定泄露边界）：PHP 源文件不可读
curl -sk --noproxy '*' -H 'Host: <TARGET_DOMAIN>' https://<ORIGIN_IP>/config.php
# 期望 404（WP 404 页）；/README.md 同样 404
# —— 证实仅非 PHP 静态清单可读，泄露范围限于清单文件

## 判定成立
≥1 条路径返回 200 + 合法 JSON（含 require / packages / content-hash 关键字），
同时 PHP 文件对照 404 → 信息泄露成立。三文件互相印证（json 声明约束、
lock 定版本、installed.json 给实际安装树），版本号以 installed.json 为准。

## 失败时的常见原因
- 404：清单不在 web 根（Composer 装在子目录，试 /<子目录>/composer.json 等）；
  或部署流水线已清理这些文件。
- 403 / 被 WAF 拦：换源站直连信道（SNI=IP），换 UA，单线程低频，别并发。
- 走 CDN 拿到缓存 404 或别的站点响应：必须带 Host 头直连源站 IP。
- vendor/ 被 nginx location 或 .htaccess 挡了但根目录两文件没挡：只报可读的部分，
  installed.json 不可读时 composer.lock 通常仍能给出全量精确版本。

## 二次验证与对照补充（task#39 finding_id=269，2026-11-05 19:23-19:35 GMT，平台流量代理直打域名）
同一日另一任务经 CDN 域名信道（https://mygiftocash.com 直连，无 Cookie）复测同一暴露，
三文件字节数与源站信道结果完全一致，证明跨信道稳定：
- GET /composer.lock → HTTP/2 200；content-type: text/plain; charset=UTF-8；
  Last-Modified: Fri, 20 Dec 2024 19:54:05 GMT（≈部署/构建时间指纹）；46083 字节；
  正文为 {"_readme":[...],"content-hash":"65c9a8f87141c77ac44bfffa60df8163",
  "packages":[{"name":"cboden/ratchet","version":"v0.4.4"}...]}
- GET /composer.json → HTTP/2 200；62 字节：{"require":{"cboden/ratchet":"^0.4.4"}}
  ——证明工程根即 Web 根，是真实文件而非缓存噪声
- GET /vendor/composer/installed.json → HTTP/2 200；application/json；48106 字节；
  含 packages[].name/version/install-path（../cboden/ratchet 等 18 项）
  ——坐实 Ratchet WebSocket 服务栈部署

新增两条对照观测（泄露边界细调）：
- GET /vendor/ → 403（目录列举关闭；≠ 目录内单个文件不可读，installed.json 仍 200）
- GET /vendor/autoload.php → 200 空体（PHP 被解释执行，源码不泄露，符合「只泄静态产物」边界）

结论：工程根=Web 根；该暴露对源站直连与 CDN 域名两条信道均稳定成立。