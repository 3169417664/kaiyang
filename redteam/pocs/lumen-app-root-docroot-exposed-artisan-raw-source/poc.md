# Lumen 应用根目录被 Web 直出 → `artisan` 源码匿名可读

## 结论

Apache vhost 的 DocumentRoot 指向了**应用根目录**（`/var/www/html/<app>/api`）而不是 `.../api/public`。
由于该目录下只有 `.php` 会被交给 PHP handler 执行，**其他所有文件都被当作静态文件原文返回**：

- `GET /<APP_PREFIX>/artisan` → 200 `text/plain`，返回 artisan 原始 PHP 源码；
- 同目录的 `.env` / `composer.json` / `config/*.php` / `storage/logs/*.log` 全部位于 URL 可达路径。

本次 `.env` 未读到，**只是被前置 Akamai 的 `.env` 签名规则 403 挡住**（响应 3838B、`<title>Solicitud bloqueada</title>`），
并非服务器侧拒绝。也就是说：这是**服务器层配置隔离缺失**，防护只存在于 CDN/WAF 规则。
一旦找到规则绕过（路径变形、大小写、尾加点/尾空格、多重编码、静态后缀混淆、直连源站等），
即可直接拿到 `APP_KEY` / `DB_*` / `SMTP_*` / 第三方 API 凭据。

风险定为 low，但价值在于**它把"读配置"从"猜漏洞"变成"找 WAF 绕过"**。

## 前置条件

1. 目标是 Lumen / Laravel 应用，URL 上能看出应用前缀（本例 `/<app>/api/`，而正常路由在 `/<app>/api/public/...`）。
2. 无需认证、无需 Cookie。
3. 需通过前置 CDN/WAF 的客户端指纹（Akamai：HTTP/2 + 完整 Chrome 头集；脚本用 `curl_cffi impersonate=chrome` 或真实浏览器）。
   纯 curl / HTTP1.1 很容易被 403「Solicitud bloqueada」误判为"不存在"。

## 复现步骤

### ① 一发判定：artisan 是否原文返回

```http
GET /<APP_PREFIX>/artisan HTTP/2
Host: <TARGET_HOST>
User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/141.0.0.0 Safari/537.36
Accept: text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8
Accept-Language: en-US,en;q=0.9
Sec-Ch-Ua: "Chromium";v="141", "Not?A_Brand";v="24", "Google Chrome";v="141"
Sec-Ch-Ua-Mobile: ?0
Sec-Ch-Ua-Platform: "Windows"
Sec-Fetch-Mode: navigate
Sec-Fetch-Site: none
Sec-Fetch-Dest: document
Upgrade-Insecure-Requests: 1
```

实际回显：`HTTP 200`、`Content-Type: text/plain; charset=UTF-8`、1094 字节，正文片段：

```php
#!/usr/bin/env php
<?php

use Symfony\Console\Input\ArgvInput;
use Symfony\Console\Output\ConsoleOutput;

/* ... | Create The Application ... */

$app = require __DIR__.'/bootstrap/app.php';
```

> **判据**：200 + `text/plain` + 正文以 `#!/usr/bin/env php` 开头且含 `bootstrap/app.php` / `Symfony\Console`
> ⇒ 应用根目录被静态直出（不是"artisan 暴露接口"，是源码原文）。

### ② 交叉确认：同一前缀确实是该 Lumen 应用

```http
GET /<APP_PREFIX>/public/provincias HTTP/2
Host: <TARGET_HOST>
```

回显：`HTTP 200 application/json` 778B

```json
{"status":"ok","data":[{"id":1,"nombre":"Ciudad Autónoma de Buenos Aires"}, ...]}
```

证明 `/<APP_PREFIX>` 前缀映射的就是应用目录（public 是它下面的一层），不是无关静态站点。

### ③ 反衬确认：`.php` 走 handler，无扩展名文件走静态

```http
GET /<APP_PREFIX>/public/index.php HTTP/2
Host: <TARGET_HOST>
```

回显：`HTTP 404` + Lumen/Whoops 错误页

```
Whoops\Exception\NotFoundHttpException
... in /var/www/html/<app>/api/vendor/laravel/lumen-framework/src/Concerns/RoutesRequests.php line 460
```

同一 vhost 下 `.php` 被 PHP 执行（返回框架 404 页，并顺带泄露绝对部署路径），
而 `artisan` 被原文返回 —— 这正是"DocumentRoot 指到了应用根目录"的典型组合特征。

### ④ `.env` 为什么读不到（重要：不要误判为"路径不可达"）

```http
GET /<APP_PREFIX>/.env HTTP/2
Host: <TARGET_HOST>
```

回显：`HTTP 403`、3838 字节、`<title>Solicitud bloqueada</title>`
—— 这是 **Akamai 的 `.env` 签名拦截规则**，不是 Apache 的 403。
因此结论应写成"服务器侧路径可达，配置隔离缺失，敏感文件仅被 WAF 遮挡"，而不是"读不到 .env"。

## 后续利用面（同目录一并试）

按收益排序：

| 路径 | 价值 |
|---|---|
| `/<APP_PREFIX>/.env` | `APP_KEY`（可离线解密/fake 会话 cookie）、DB、SMTP、第三方 token |
| `/<APP_PREFIX>/.env.bak` `.env.old` `.env.example` `.env.local` | 同上，且后缀不同可能不命中 WAF 规则 |
| `/<APP_PREFIX>/composer.lock` / `composer.json` | 精确框架与依赖版本（可离线比对已知问题） |
| `/<APP_PREFIX>/config/*.php` | 自定义密钥、内网地址、第三方 key |
| `/<APP_PREFIX>/storage/logs/*.log` | 历史异常栈、SQL、账号线索 |
| `/<APP_PREFIX>/routes/*.php` | 全量路由表，比盲扫目录高效得多 |

拿到 `APP_KEY` 后可：Laravel/Lumen 的 AES-CBC cookie 离线解密 → 伪造/还原会话；配合 DB 凭据评估直连。

## 失败时的常见原因

| 现象 | 原因 / 处理 |
|---|---|
| 403 固定长度、正文为拦截页（`Solicitud bloqueada` 等） | 前置 WAF 规则，不是路径错。换指纹（HTTP/2 + Sec-Ch-Ua/Sec-Fetch-*、curl_cffi impersonate=chrome）或降速重试 |
| 404 | 应用前缀猜错。从前端页面里的 XHR/asset 路径反推真实前缀 |
| 200 但正文是站点 HTML 首页 | 前端路由用了 try_files 兜底，静态直出不存在，本条不成立 |
| `artisan` 403 但 `public/index.php` 正常 | vhost 只暴露了 public，不成立 |
| 200 且正文像源码但首字节是 `<html>` / 有挑战脚本 | 把 WAF 挑战页当成了源码，看 Content-Length 与首字节再判 |
| `.env` 404 而 artisan 200 | 文件确实不存在（或 vhost 单独 deny 了 dotfile），改试 `.env.example` / `composer.json` |

## 修复建议（交付用）

1. DocumentRoot 必须指向 `public/`，禁止整个应用根目录可访问；
2. Apache 侧对应用目录加 `Require all denied` 或用 `<Directory>` 白名单，只放行 `public`；
3. `.env` 等 dotfile 在 Web 服务器层拒绝（`<FilesMatch "^\.">` / nginx `location ~ /\.`），不要依赖 CDN 规则；
4. 生产关闭 `APP_DEBUG`，异常不落响应体（参见关联条目）。

## 关联条目

- `lumen-cotiz-api-public-exception-message-sql-leak`（id=524）：同一 Lumen 应用在 `/<APP_PREFIX>/public/` 的未捕获异常回显 SQL 与 PHP 内部错误；两者共用同一套 Akamai 指纹前置条件。