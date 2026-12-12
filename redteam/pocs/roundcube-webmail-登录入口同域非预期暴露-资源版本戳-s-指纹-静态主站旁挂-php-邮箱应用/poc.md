# Roundcube Webmail 登录入口同域非预期暴露 + 资源版本戳指纹

## 一、适用与前置

- 目标主站可能是纯静态站（Astro/Next/Vite 等，无表单、无 API、无后台），但**同域旁挂**了一套 PHP 应用（常见于历史遗留、邮件系统、运维面板）。
- 零账号 / 零 Cookie / 零 Token，只读 GET。
- 必须 `curl -sk --noproxy '*'` 直连（平台 mitmproxy 对该类域 TLS 握手失败 → 全阴性假结论）；串行 ≥1s。

## 二、复现步骤

```bash
H='https://<target>'

# 1) 入口探测：不要只打 /，要打完整 index.php
curl -sk --noproxy '*' -D - -o /dev/null "$H/roundcube/index.php"
# 命中：HTTP/2 200
#   set-cookie: roundcube_sessid=...; path=/; secure; HttpOnly
#   x-frame-options: sameorigin
#   content-language: en

# 2) 取登录页正文（确认是 Roundcube 而非伪造 200）
curl -sk --noproxy '*' -o rc_index.html -w '%{http_code} %{size_download}\n' "$H/roundcube/"
grep -oiE 'roundcube[^"<]{0,40}|version[^"<]{0,30}' rc_index.html
# 期望：<title>Roundcube Webmail :: Welcome to Roundcube Webmail</title>
#       Roundcube Webmail Login / Roundcube Dev Team

# 3) 版本指纹：静态资源 ?s=<unix 时间戳>
grep -oE '(styles\.min\.css|app\.min\.js)\?s=[0-9]+' rc_index.html
date -u -d @$(grep -oE '\?s=[0-9]+' rc_index.html | head -1 | cut -d= -f2) '+%F %T UTC'
# 例：s=1688291673 → 2023-07-01，与 Roundcube 1.6.x 发布期对齐

# 4) 登录端点与表单结构（供后续受控口令/CVE 验证）
curl -sk --noproxy '*' -o rc_login.html -w '%{http_code} %{size_download}\n' "$H/roundcube/?_task=login"
grep -oE '<input[^>]*>' rc_login.html
# 期望字段：_token / _task=login / _action=login / _timezone / _url /
#          _host（默认 localhost:143，可改）/ _user / _pass

# 5) 阴性对照（排除全站统一 200 兜底）
curl -sk --noproxy '*' -o /dev/null -w '%{http_code} %{size_download}\n' "$H/zzzrandom-$RANDOM"
# 期望 404 且为前端框架错误页（如 Astro 错误页），与 5KB 级 PHP 应用页语义完全不同
```

## 三、判据

1. `/roundcube/index.php` 返回 `200`，并下发 `roundcube_sessid` Cookie（`path=/; secure; HttpOnly`）+ `x-frame-options: sameorigin`；
2. 页面 title/正文含 `Roundcube Webmail`，不是通用 200 兜底；
3. `?s=<unix秒>` 可换算为具体日期，用于**估算构建时间**并与 Roundcube 分支发布期对照（只能给区间，不能当精确版本号）；
4. `/?_task=login` 返回完整登录表单（`_user` / `_pass` / `_host` / `_token`）；
5. 同域随机路径返回 404 且体积/语义与 `/roundcube/` 明显不同。

## 四、影响与后续

- 纯静态站旁挂可公网直访的 PHP 邮箱应用 = **独立可利用面与凭据验证入口**，主站 11 个页面无表单/无 API/无后台时，这往往是唯一具备业务逻辑的可交互系统。
- 版本戳落在 2023-07 时，与 Roundcube 多项公开 CVE 区间重叠（例：CVE-2023-43770、CVE-2024-42009/42008、CVE-2025-49113 反序列化链）。**注意：`?s=` 只是构建时间，不等于精确版本**，需再用 `composer.lock`/`CHANGELOG`/插件 403-404 oracle 等确认精确版本（参见库内 Roundcube 资产泄露条目）。
- 登录表单默认 `_host=localhost:143` 且用户可改，可作 IMAP 主机探测/服务端请求类测试（未验证，勿当结论）。
- 口令尝试属高动静动作（Cloudflare + 账号锁定），必须先过 guard 并限速，绝不能盲爆。

## 五、失败/假阴性常见原因

| 现象 | 原因与处理 |
|---|---|
| `/roundcube` 301/302 | 缺尾斜杠或需跟随重定向；用 `/roundcube/` 或 `-L` |
| 只打主站根路径全 404 | 未做目录枚举；需枚举 `/roundcube/`、`/webmail/`、`/mail/` 等常见旁挂路径 |
| 000 / TLS EOF | 走了代理；必须 `--noproxy '*'` |
| 把 `?s=` 当成版本号 | 它是资源构建/更新时间戳，只能换算日期定区间 |
| 5KB 页面被当成 200 正常页 | 必须做随机路径 404 对照，确认非统一兜底 |