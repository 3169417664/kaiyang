# nginx 访问控制作用域缺陷：location / 的 allow+auth_basic 不被 location ~ \.php$ 继承

## 一、原理（为什么成立）

nginx 的 `allow / deny / auth_basic / auth_basic_user_file / satisfy` **只在他们所在的 context 及其子 context 生效**。
写在 `location /` 里，**不会**被同级的 `location ~ \.php$` 或 `location = /favicon.ico` 继承。
只有写在 `server { }` 级（或 `http` 级）才会被所有 location 继承。

典型错误配置（管理面 phpMyAdmin）：

```nginx
server {
    listen 80;
    server_name pma.example.com;
    root /usr/share/phpMyAdmin;
    index index.php;

    location / {
        allow 127.0.0.1;
        allow <admin_ip>;          # 运维自己的出口
        deny  all;
        auth_basic "Restricted Area";
        auth_basic_user_file /etc/nginx/.htpasswd;
        satisfy any;               # IP 命中 或 口令正确，任一即可
    }

    location ~ \.php$ {
        try_files $uri =404;
        fastcgi_pass unix:/var/run/php-fpm/php-fpm.sock;
        include fastcgi_params;
    }
}
```

结果：`GET /` 返回 401，但 `GET /anything.php` 既不 allow/deny 也不 auth_basic，
任意 IP 直通 PHP-FPM，phpMyAdmin 的登录面等于**匿名暴露**。

`location = /favicon.ico {...}` 之类的精确匹配 location 同样常见遗漏。

## 二、前置条件

1. **目标域名 A 记录直指源站**，中间没有 CDN / WAF。
   - 判据：`dig +short <vhost>` 得到的 IP 用 `curl -k https://<IP>/ -H 'Host: <vhost>'` 能拿回站点本体（首页 md5 与边缘一致，或该域名本来就没有边缘）。
   - 若在 Cloudflare / Akamai 后面，请求永远到不了源站，本路线不可打。
2. 你的出口 IP 不在 allow 名单里（通常必然成立）。
3. 站点用 nginx 承载 PHP（`location ~ \.php$` + fastcgi_pass）。

## 三、三步判据（照抄可复现）

```bash
IP=<源站IP>; H=<vhost>
# ① 基线：证明 guard 确实存在（401 + Basic 挑战）
curl -I -H "Host: $H" http://$IP/
#   -> HTTP/1.1 401, WWW-Authenticate: Basic realm="Restricted Area"

# ② 关键一发：PHP location 有没有鉴权
curl -I -H "Host: $H" http://$IP/zz-nosuch.php
#   -> HTTP/1.1 404, 548B nginx 默认 404（**不是 401**）
#      404 是"绕过成功"的强证据：说明请求已进入 location ~ \.php$
#      并被 try_files $uri =404 正常处理，全程没有 challenge

# ③ 证明 handler 真的执行了业务代码（不只是路由进了 location）
curl -D - -H "Host: $H" http://$IP/index.php
#   -> HTTP/1.1 500, Content-Type: text/html; charset=UTF-8, body 0B，无 WWW-Authenticate
#   500 = PHP-FPM 已执行 phpMyAdmin 入口但应用/环境报错（session 目录权限、config.inc.php 缺失、扩展缺失等）
#   Content-Type 由 PHP 给出（不是 nginx 默认错误页）即已落地到 FPM

# ④ 精确匹配 location 的遗漏（可选）
curl -I -H "Host: $H" http://$IP/favicon.ico     # 200 → 该 location 同样无鉴权
```

## 四、判据速查表

| 响应 | 含义 |
|---|---|
| `/` → 401 + WWW-Authenticate | guard 存在（基线成立） |
| `/*.php` → 404 nginx 默认页 | **绕过成立**（进了 PHP location，无 challenge） |
| `/*.php` → 401 + WWW-Authenticate | guard 在 server 级或被 include，本路线不成立 |
| `/*.php` → 500 + `text/html; charset=UTF-8` | PHP-FPM 已执行，鉴权被绕过；应用层报错不影响"绕过"结论 |
| `/*.php` → 404 + `Content-Type: text/html` 但体积与 nginx 默认页不同 | 应用层 404，同样已过鉴权 |

## 五、常见失败原因（假阴性的来源）

1. **只测 `/` 看到 401 就收手** —— 最常见误判。必须显式测 `*.php`。
2. **目标在 CDN 后面**：`--resolve` 到源站 IP 才发现源站不响应该 vhost，或响应是边缘的 401/403。
3. **auth 写在 server 级**：此时 `*.php` 也 401，配置本身没有作用域缺陷，换目标。
4. **`try_files $uri =404` 让人误以为"文件不存在"**：404 恰恰是绕过成功的证据（nginx 在 auth 之后才会走到 try_files；能返回 404 说明根本没有 auth 阶段）。
5. **`satisfy any` 的语义陷阱**：它只影响"任一条件满足即放行"，真正问题在于 PHP location 一个条件都没写。排查时不要纠结 satisfy。
6. **代理污染**：本机有系统代理时 curl 必须 `--noproxy '*'`，否则 401/500 长度与头都可能被改写。

## 六、拿到执行面之后

管理面暴露本身就是 medium 级问题（攻击面 = phpMyAdmin 登录/爆破、已配置的 SQL 执行）。评估时：

- 用 `GET /index.php?route=/`、`/export.php`、`/import.php`、`/db_structure.php` 等入口确认 500 是否只是环境问题（换参数/换路径仍 500 = 应用层坏，非鉴权拦）。
- 若 phpMyAdmin 能正常渲染（200），即为**匿名 phpMyAdmin 登录面**，可进一步评估：暴力破解（注意 phpMyAdmin cookie 加密串未知时登录请求可能直接被拒）、已知 CVE（仅在版本可见时判断，不要猜版本）。
- 修复建议：把 `allow/deny/auth_basic/satisfy` 从 `location /` **上移到 `server` 级**，或显式在每个 `location ~ \.php$` / `location = ...` 内重复一遍。