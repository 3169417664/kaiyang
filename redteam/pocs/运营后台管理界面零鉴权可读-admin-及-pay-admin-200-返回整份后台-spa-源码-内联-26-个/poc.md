# 运营后台 SPA 零鉴权可读 → 全量管理端点与认证契约泄露

## 适用/前置
- 目标为「单文件后台 SPA」形态：后台页面把整份前端（HTML + 内联 JS）作为一个响应返回，管理 API 与前台同域。
- 零账号 / 零 Cookie / 零 Authorization / 零 token，公网可达 HTTPS 443。
- 本环境有平台 mitm 代理时必须 `curl --noproxy '*'` 直连（走代理会出现响应改写/不录制 = 假阴性）；带桌面 Chrome UA。
- 串行间隔 ≥1.5s，纯只读 GET，无副作用。

## 步骤 1：主判据 —— 后台页匿名 200 且正文是完整 SPA
```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
H='https://<TARGET>'
curl -sS -k --noproxy '*' -A "$UA" -D hdr.txt -o admin.html \
  -w '\n[http=%{http_code} len=%{size_download} ct=%{content_type}]\n' "$H/admin"

grep -iE '^(HTTP/|content-type|cache-control|x-frame-options|content-length)' hdr.txt
grep -oE '<title>[^<]*</title>' admin.html
wc -c admin.html
```
命中判据（必须同时成立）：
1. HTTP 200；
2. `Content-Type: text/html`；常见 `Cache-Control: no-store`、`X-Frame-Options: DENY`；
3. 体积为整份后台构建（本例 113970B，明显大于普通登录页）；
4. `<title>` 含「运营后台/管理后台」类字样，正文可直接 grep 到大量 `api('...')` 调用。

## 步骤 2：第二条等价入口（同体校验）
该形态站点常同时挂两个后台路径（如 `/admin` 与 `/pay-admin`）。逐字节比对：
```bash
curl -sS -k --noproxy '*' -A "$UA" -o pay-admin.html -w '%{http_code} %{size_download}\n' "$H/pay-admin"
md5sum admin.html pay-admin.html     # 相同 = 同一份 SPA、同一泄露面
```
两条入口都要报，避免只报一条被当成孤例。

## 步骤 3：从响应体提取端点清单与认证契约
```bash
# 端点路径（api('...') 封装）
grep -oE "api\('([^']+)'" admin.html | sort -u

# 每个端点的方法与 body 字段（取 api() 调用的上下文）
grep -oE "api\('[^']+'.{0,200}" admin.html | sed 's/\\n/ /g'

# 认证契约
grep -oE "x-admin-token|localStorage|sessionStorage|Authorization" admin.html | sort | uniq -c
```
本例提取结果（26 个路径，供同类站比对结构）：
| 端点 | 方法 / body |
|---|---|
| /api/admin/orders/ | POST JSON.stringify({status...}) |
| /api/admin/orders/batch-status | POST {ids} |
| /api/admin/cdkeys | GET；POST {productId...} |
| /api/admin/cdkeys/status | POST {codes...} |
| /api/admin/cdkeys/mark | POST {code...} |
| /api/admin/cdkeys/remove | POST {code...} |
| /api/admin/redeem-logs | GET |
| /api/admin/users | GET |
| /api/admin/users/password | POST {username,password} |
| /api/admin/users/agent | POST {userId} |
| /api/admin/users/prices?user= | GET；POST {userId} |
| /api/admin/catalog | GET；POST |
| /api/admin/catalog/soldout | POST |
| /api/admin/catalog/toggle | POST |
| /api/admin/catalog/delete | POST |
| /api/admin/content | GET；POST |
| /api/admin/faq | POST {id,action,q} |
| /api/admin/payments | GET；POST {id} |
| /api/admin/agent | GET |
| /api/admin/agent/settings | POST {open} |
| /api/admin/agent/applications | POST {userId} |
| /api/admin/agent/products | POST |
| /api/admin/detections | GET |
| /api/admin/payment-tests | GET；POST {amountCny} |
| /api/admin/payment-tests/{id} | POST |
| /api/admin/summary | GET |

认证契约（源码 `api()` 封装处明文）：
- 登录体：`{username, password}`；
- 成功后 token 写入 `localStorage` 的 `btt_admin_session`；
- 此后所有管理请求以请求头 `x-admin-token: <token>` 携带（不是 Cookie、不是 Bearer）。

## 步骤 4：边界验证（决定定级，必做）
对上面每个路径零 Cookie 打一遍，并用伪造 token 复测：
```bash
for p in orders/ cdkeys redeem-logs users users/password catalog content faq payments agent agent/settings detections payment-tests summary; do
  curl -sS -k --noproxy '*' -o /dev/null -w "$p %{http_code} %{size_download}\n" "$H/api/admin/$p"
done
curl -sS -k --noproxy '*' -H 'x-admin-token: forged-123456' -o /dev/null -w 'forged %{http_code} %{size_download}\n' "$H/api/admin/summary"
```
本例结果：全部 **403 / 21B**（前缀级 guard 先于路由匹配，任何子路径都进不到 handler），伪造 `x-admin-token` 同样 403。

## 判据汇总
- 成立（info-expose）：`/admin` 与备用后台路径匿名 200 + 完整 SPA + 可提取端点清单/认证契约。
- 不成立：返回 302/307 到登录页、返回体积很小的登录壳、或正文已拆分为无可读逻辑的压缩 chunk（此时需转为 chunk 收割，不等于本条）。
- **不得升级为 unauthorized**：只要 `/api/admin/*` 任一鉴权后的写端点仍 403/401，本条就只能定 low（信息过度暴露），不能写成"后台未授权访问"。

## 失败时的常见原因
1. **走了代理**：平台 mitm 代理对该类域名常改写响应或 TLS EOF → 000/502；必须 `--noproxy '*'`。
2. **UA 被边缘拦**：默认 curl UA 可能被 Cloudflare 挑战；换 Chrome UA。
3. **路径大小写/尾斜杠**：`/Admin`、`/admin/` 可能落到不同路由，两个都试。
4. **缓存命中旧版本**：`Content-Length` 与历史值差异大时加 `-H 'Cache-Control: no-cache'` 复测。
5. **站点已改版**：后台拆到独立子域或改用 hash 路由（`/admin#/login`）时，主路径可能只回壳，需从首页/robots.txt 重新找入口。

## 后续利用（拿到清单后怎么用）
按清单做**定向**验证，不要盲扫：
- 登录口只做弱凭据验证（同入口 ≤50 次、≤5 分钟，禁止字典强度验证）；
- 优先只读端点（summary/orders/cdkeys/users/redeem-logs）验证鉴权是否真的统一；
- 注意端点方法差异：同一路径 GET 可能被 guard 放行而 POST 被拦（或反之），逐方法测；
- `x-admin-token` 是自定义头而非 Cookie，若发现签名/随机性缺陷再单独立条。