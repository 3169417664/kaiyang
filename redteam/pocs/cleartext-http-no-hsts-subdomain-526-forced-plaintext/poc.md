# 明文 HTTP 承载生产登录 + 全站无 HSTS + 子域 443 恒 526 ⇒「可选明文」变成「被迫明文」

实例：web.ceopay.site / api.ceopay.site / ceopay.site / www.ceopay.site（源站 35.154.115.247）
来源：task#237 / finding_id=3381（verdict=verified，status=confirmed）
定级：high（传输层缺陷确定成立；实际窃取凭据需处于客户端与边缘之间的网络路径）

## 适用面
- 主域与 web/api/www 子域统一前置 Cloudflare
- 源站为单台 nginx + Java 单体（platform-web SPA，构建号形如 `BUILD-yyyyMMdd-HHmm`）
- 管理后台走 `/admin/auth/login`，H5 走 `/app/auth/login`；会话是响应体 `accessToken` 写入 localStorage，**无 Cookie**

## 判据（缺一条都不能定论）

| # | 判据 | 为什么必须 |
|---|---|---|
| 1 | 四个主机 80 端口全部无 `Strict-Transport-Security` | 浏览器永远不会被升级到 TLS |
| 2 | 80 的跳转 `Location` 仍是 `http://` | 没有 80→443 强制，不是"会自动跳 https" |
| 3 | 80 端口 TLS 握手直接失败（record layer / packet length 错） | 证明 80 上不可能是 TLS，只能是明文 |
| 4 | 80 上的登录接口返回**业务级** JSON（业务错误码 + 应用时间戳） | 排除 CF 拦截 / 526 / 405 / 兜底页，证明后端真的消费了口令 |
| 5 | 响应无 `Set-Cookie`，会话在响应体 token 里 | 明文段截获即可重放，不需要再解 Cookie |

## 步骤 1：HSTS 与强制跳转普查（四个主机）

```bash
for h in web.example.com api.example.com example.com www.example.com; do
  printf '%-24s ' "$h"
  curl -sI --noproxy '*' "http://$h/" | grep -i '^strict-transport-security' || echo '(no HSTS)'
done

# 跳转目标是否是 https
curl -sI --noproxy '*' "http://web.example.com/"
# 缺陷成立：HTTP/1.1 302 Found / Location: http://web.example.com/m.html   ← 跳到明文自身
# 已修复：  Location: https://web.example.com/m.html

# CF "Always Use HTTPS" 是否开启：随机不存在路径应 301 到 https
curl -sI --noproxy '*' "http://web.example.com/x-nonexistent-$RANDOM" | head -5
# 四主机全部 200 ⇒ CF 未开 Always Use HTTPS
```

## 步骤 2：证明 80 端口只能是明文

```bash
echo | openssl s_client -connect api.example.com:80 2>&1 | head -5
# 缺陷成立：packet length too long / record layer failure / wrong version number
# 若能握手成功 ⇒ 80 也跑 TLS，本条不成立
```

## 步骤 3：证明后端在明文上真实比对凭据

```bash
# 只用随机不存在用户名 + 错口令；不做口令强度尝试、不打 admin
curl -s --noproxy '*' -X POST "http://web.example.com/admin/auth/login" \
  -H 'Content-Type: application/json' \
  --data-raw '{"username":"zz_probe_<rand>","password":"WrongPass!1"}' \
  -w '\n|%{http_code}\n'
# 缺陷成立：HTTP 200 + {"code":401,"message":"用户名或密码错误","data":null,"timestamp":<13位>}
# 判读：业务 401 + 应用时间戳 = 后端真实查库比对；不是 526 / 405 / CF 兜底页

curl -s --noproxy '*' -X POST "http://api.example.com/admin/auth/login" \
  -H 'Content-Type: application/json' \
  --data-raw '{"username":"zz_probe2_<rand>","password":"WrongPass!1"}'
# 同形业务 401 ⇒ api 子域的明文口也是真业务口

# H5 面：服务端以明文 rawPassword 语义接收口令
curl -s --noproxy '*' -X POST "http://api.example.com/app/auth/login" \
  -H 'Content-Type: application/json' \
  -d '{"phone":"9999999999","rawPassword":"WrongPass!1"}'
# 期望：{"code":400,"message":"rawPassword cannot be null",...}
# 只要回显里出现 rawPassword 这个字段名，就说明口令以明文字段过网
```

## 步骤 4：★把「可选明文」变成「被迫明文」（本条核心）

```bash
# 规范 HTTPS 入口是否可用
curl -s -o /dev/null -w '%{http_code}\n' "https://api.example.com/"
# 缺陷成立：526（body 仅 "error code: 526"）

# 明文口是否同一源站
curl -s -o /dev/null -w '%{http_code} %{size_download}\n' "http://api.example.com/"
# 期望：200 + 固定字节数

# 直连源站 IP 用 Host 头复核：md5 必须与经 CF 的明文口逐字节相同
curl -s -H 'Host: api.example.com' "http://<ORIGIN_IP>/" | md5sum

# 526 根因：源站有没有给这个 SNI 配证书
echo | openssl s_client -connect <ORIGIN_IP>:443 -servername api.example.com 2>/dev/null \
  | openssl x509 -noout -subject -issuer -ext subjectAltName
# 缺陷成立：落到自签名默认 vhost（CN 是别的主域，SAN 不含 api.example.com）

echo | openssl s_client -connect <ORIGIN_IP>:443 -servername web.example.com 2>/dev/null \
  | openssl x509 -noout -subject -issuer
# 对照：该 SNI 有正常 Let's Encrypt 证书，Verify return code 0
```

**判读**：526 的成因是**源站没有为该 SNI 配 server_name / 证书，落到自签名默认 vhost**，不是临时故障。
任何按子域语义把 API baseURL 写成 `https://api.example.com` 的客户端 100% 失败；
能跑通的唯一写法是 `http://api.example.com` —— 此时 `/v1.x` 的 AK/SK HMAC 签名原串（含明文档号头）、
Bearer token、手机号与 OTP 全部明文过网。

## 步骤 5：会话形态（截获即重放）

```bash
curl -s -D- --noproxy '*' -X POST "http://web.example.com/admin/auth/login" \
  -H 'Content-Type: application/json' -d '{...}' | grep -i set-cookie
# 期望：空 —— 无 Cookie

curl -s --noproxy '*' "http://web.example.com/m.html" \
  | grep -o "localStorage\['[a-z_]*'\]" | sort -u
# 典型：localStorage['token'] / localStorage['h5_token']
# 请求时以 Authorization: Bearer <token> 发出 ⇒ 明文段截获 token 后无需解 Cookie 即可直接重放
```

## 失败常见原因

| 现象 | 原因 |
|---|---|
| curl 000 / TLS EOF / 空响应 | 走了本机或平台代理。必须 `--noproxy '*'` 或 `trust_env=False` |
| 80 上 301/308 到 https | 已开 CF Always Use HTTPS 或 nginx 跳转，本条不成立 |
| 80 上 403 / "Attention Required" | 命中 CF WAF/challenge，不是业务层回显，不能用来证明凭据被比对 |
| 405 / 404 | 打错入口（管理后台在 web 子域，业务网关在 api 子域） |
| 443 正常 200 | 该子域证书齐全，不存在"被迫明文"这一层，只保留"无 HSTS"的单层结论 |
| 526 但源站 IP 直连 443 也失败 | 源站整体 443 不可用，另论 |

## 边界（如实登记）
- 本条只证**传输层缺陷 + 强制明文**，不含"已截获真实凭据"。
- 实际窃取需处于客户端与 Cloudflare 边缘之间的网络路径（同网段 / 公共 WiFi / 透明代理 / 运营商侧）。
- 未做口令强度尝试、未对 admin 账号尝试、未注册、未取 token。

## 修复
1. 全站 HSTS：`Strict-Transport-Security: max-age=31536000; includeSubDomains; preload`
2. Cloudflare 开 Always Use HTTPS + 源站 80→443 301
3. 给 api 子域在源站补 server_name + 有效证书（或把它从"唯一 API 入口"里摘掉）
4. 会话改 HttpOnly + Secure Cookie，避免 localStorage 被明文段/XSS 直接读取