# Django 全站 CSRF 校验被自定义中间件禁用 —— 验证与机理取证

## 0) 前置
- 目标为 Django 站点（`/admin/` 登录页是最常见的落点；也可用业务表单端点）。
- 零凭据、零 Cookie 即可判定；**不要对真实账号提交口令**，用户名/口令一律用自造占位。
- 执行机有系统代理时加 `--noproxy '*'`，否则代理自身返回的 5xx/拦截页会污染判据。
- 有 CDN 时优先双通道：CDN 域名 + 源站 IP 带 `Host` 头直连，两边结果一致才算稳。

## 1) 三态基线（必须一起看）

```bash
H=reports.<domain>          # 或任意 Django 主机
J=/tmp/csrf.jar

# a) 前端机制是否在位：GET 登录页，期望 200 且下发 csrftoken Cookie
curl -sk --noproxy '*' -c $J -D - -o login.html -w 'a) %{http_code} %{size_download}\n' https://$H/
grep -i '^set-cookie: *csrftoken' login.html.headers 2>/dev/null || true
# 关键特征：Set-Cookie: csrftoken=<...>; Domain=<主域>; Path=/   ← 说明表单本应带 token

# b) 主判据：不带 csrfmiddlewaretoken、Origin 为任意外部域，POST 登录端点
#    期望（存在漏洞）= 200 + 业务层错误文案；安全实现 = 403 "CSRF verification failed. Request aborted."
curl -sk --noproxy '*' -X POST \
  -H 'Origin: https://evil.example' \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  --data 'username=zzq_artex_nouser&password=zzq_artex_nopass&next=/admin/' \
  -o post.html -w 'b) %{http_code} %{size_download}\n' \
  https://$H/admin/login/
grep -o 'Please enter the correct username and password[^<]*' post.html
grep -o 'CSRF verification failed[^<]*' post.html

# c) 对照：带上真实页面里的 token 再发一次，两种情形返回同一业务文案
#    → 说明服务端根本没在 CSRF 层做判断，不是"这次刚好放行"
```

判据：
- `b)` 返回 **200**，正文含 `Please enter the correct username and password for a staff account`（或其它业务层报错/成功页）
  → CSRF 校验被绕过；
- `b)` 返回 **403** + `CSRF verification failed. Request aborted.`
  → CsrfViewMiddleware 正常，本漏洞不成立，收手；
- `a)` 必须看到 csrftoken，否则可能整站根本没有 CSRF 机制（另一类问题），或它压根不是 Django 表单流程。

## 2) 机理取证：从 DEBUG 技术页读 MIDDLEWARE

同主机发一个「存在但无尾斜杠」的 POST，让 CommonMiddleware 的 APPEND_SLASH 分支抛 RuntimeError，拿到 DEBUG technical 500 页（前提 DEBUG=True）：

```bash
curl -sk --noproxy '*' -X POST -H 'Content-Type: application/x-www-form-urlencoded' \
  --data 'x=1' -o r500.html -w 'c) %{http_code} %{size_download}\n' https://$H/admin
grep -o '<title>[^<]*</title>' r500.html

python3 - <<'EOF'
import re, html
s = open('r500.html', encoding='utf-8', errors='replace').read()
blk = s.split('id="settings-info"')[-1][:200000]
txt = html.unescape(re.sub('<[^>]+>', '', blk))
for k in ('MIDDLEWARE', 'CSRF_COOKIE_SECURE', 'SECURE_SSL_REDIRECT',
          'SECURE_HSTS_SECONDS', 'SESSION_COOKIE_SAMESITE', 'DEBUG'):
    for m in re.finditer(k + r'[^\n]{0,600}', txt):
        print(m.group(0)[:600]); print('---')
EOF
```

典型机理输出（本例）：

```
MIDDLEWARE = [
 'django.middleware.security.SecurityMiddleware',
 'django.contrib.sessions.middleware.SessionMiddleware',
 'django.middleware.common.CommonMiddleware',
 '<app>.middle.DisableCSRFMiddleware',        # ← 自定义中间件，替换了 CsrfViewMiddleware
 'django.contrib.auth.middleware.AuthenticationMiddleware',
 'django.contrib.messages.middleware.MessageMiddleware',
 'django.middleware.clickjacking.XFrameOptionsMiddleware']
CSRF_COOKIE_SECURE = False
SECURE_SSL_REDIRECT = False
SECURE_HSTS_SECONDS = 0
```

要点：标准 Django 的 `django.middleware.csrf.CsrfViewMiddleware` **完全不在列表里**，位置被 `<app>.middle.DisableCSRFMiddleware` 顶掉。该类通常只是空 `__call__`（直接 `get_response(request)`）或对全部路径 `csrf_exempt`。

拿不到 DEBUG 页时，用行为面代替机理面：`b)` 200 + `c)` 200 同文案，且响应头无 `Vary: Cookie` 相关变化，也足以定性。

## 3) 为什么"无 CSRF 校验"在这个组合下等于可利用

- Django 1.11 的 session Cookie 不带 `SameSite`（`SESSION_COOKIE_SAMESITE` 参数是 2.1 才引入）→ 第三方页面发起的跨站 POST **会**携带管理员会话。
- 因此攻击者页面 `<form action="https://$H/admin/..." method="POST">` 自动提交即可：
  - **login CSRF**：把受害者浏览器登进攻击者控制的账号，后续受害者在该账号下产生的行为/数据被攻击者读取；
  - 已登录态下跨站驱动 admin 增删改、报表导出、用户/代理状态变更等任意状态变更操作；
  - 若目标同时开放匿名会话（Django 默认会为匿名访问 Set-Cookie），攻击面进一步扩大。
- 叠加 `DEBUG=True`（settings 全量泄露）+ admin 公网暴露，攻击者能直接锁定可利用的具体 URL 与参数。

## 4) 失败 / 误报排查

| 现象 | 原因与处理 |
|---|---|
| `b)` 返回 403 + `CSRF verification failed. Request aborted.` | CsrfViewMiddleware 正常工作，无此漏洞；换其它端点/主机再试，别硬套 |
| `b)` 返回 302 到 `/admin/login/?next=` | 该路径要求登录，请求在 CSRF 层之前就被重定向，判据无效；改用 `/admin/login/` 本身或同站匿名表单端点 |
| `a)` 没有 csrftoken | 站点不是 Django 表单流程，或前端已改造成 token 放 header；先确认技术栈 |
| 500 页只有几十字节 / 纯文本 | DEBUG=False 或前置反代替换错误页 → 只能走行为面判据（第 1、3 步） |
| 403/412/人机挑战 | WAF 拦 POST；换 UA、降速、或直连源站 IP + `Host` 头 |
| 代理返回 502/504/9B | 加 `--noproxy '*'` |
| 400 DisallowedHost | `Host` 不在 `ALLOWED_HOSTS`，改回真实域名或换 `ALLOWED_HOSTS` 内的内部域名 |

## 5) 边界与副作用
- 全程只读探测：只用不存在的账号/口令，观察 CSRF 层是否放行，不触碰真实凭据。
- 不写数据：验证 state-changing 端点前先用无效 ID/无副作用参数，避免真的改生产配置。
- 报告中把"CSRF 保护失效"与"具体某个业务操作可被跨站驱动"分开写：前者是控制缺失，后者才需要登录态或权限条件支撑。