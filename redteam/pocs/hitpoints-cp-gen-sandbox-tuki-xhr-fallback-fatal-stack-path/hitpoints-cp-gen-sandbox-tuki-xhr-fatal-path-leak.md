## 复现记录（脱敏后原样保留）

### 环境
- 目标: https://cp-gen-sandbox.hitpoints.com/  (组件: HitPoints cpanel 生成器, Tuki 自研 PHP 框架)
- 出口: 本机 Linux bash + curl，`--noproxy '*'` 直连（该出口无 Cloudflare 挑战）
- 时间: 2026-11-19 23:3x UTC
- 凭据: 无（匿名）

### 请求 1 —— 定性
```
GET /act/index HTTP/2
Host: cp-gen-sandbox.hitpoints.com
X-Requested-With: XMLHttpRequest
User-Agent: Mozilla/5.0
```

响应：
```
HTTP 200
Content-Type: text/html
Content-Length: 592

<br />
<b>Fatal error</b>:  Uncaught Error: Cannot use object of type UUsers as array in /var/www/hitpoints-cpanel-gen/controllers/DenyController.php:5
Stack trace:
#0 [internal function]: DenyController->mainAction()
#1 /var/www/hitpoints-cpanel-gen/library/Tuki/Controller.php(102): Tuki_Controller->dispatch()
#2 /var/www/hitpoints-cpanel-gen/library/Tuki.php(147)
#3 /var/www/hitpoints-cpanel-gen/public/index.php(52)
```

### 请求 2 —— 证明是全局兜底（非特定 action）
```
GET /zzq9k2m4/index HTTP/2
Host: cp-gen-sandbox.hitpoints.com
X-Requested-With: XMLHttpRequest
```
响应：HTTP 200 / 592B，与请求 1 同 sha。

### 判据
- 200 + 592B + `Fatal error` + 绝对路径 `/var/www/hitpoints-cpanel-gen/...` ⇒ display_errors 开启。
- 两发不同路径同 sha ⇒ Tuki 全局 XHR 兜底分发到 DenyController，任意路径都会走到；不是业务端点报错。
- 泄露面：docroot 绝对路径、controllers/library/public 目录分层、Tuki.php 与 index.php 行号。
- 未泄露数据、凭据、SQL 错误；仅情报级（low）。

### 产物（原始）
- /opt/artex/data/tasks/6/i26699/gx__act_index.body
- /opt/artex/data/tasks/6/i26699/gx__zzq9k2m4_index.body
