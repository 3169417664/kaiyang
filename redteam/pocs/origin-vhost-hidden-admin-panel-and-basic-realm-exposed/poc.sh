# 源站多 vhost 管理面枚举（自动发卡/电商站场景）

## 适用面
主业务域挂 Cloudflare（或其它 CDN），但源站同一台 Caddy/nginx 还并排反代了若干**不在正式导航里**的
子域：自研管理后台、Basic 认证的运维面、内部 JSON API。它们的 A 记录往往直指源站、不经过 CDN，
因此可被匿名访问。发现本身即 info-expose，配合后续口令验证/JS 审计/接口未授权测试使用。

## 前置条件
- 能访问公网；源站 IP 已知（证书测绘、DNS 历史、同厂站点反查任一路径）。
- 本机若有系统代理，**必须** `--noproxy '*'`，否则流量回 CDN 边缘，Host 头伪造无效且判据被污染。
- 源站若为 Caddy，curl 默认 TLS1.3 ClientHello 可能直接返回 `internal error`：
  统一加 `--tls-max 1.2`，或改走 `openssl s_client -tls1_2`。

## 脚本
```bash
#!/usr/bin/env bash
# usage: bash origin_vhost_admin_surface_scan.sh <ORIGIN_IP> <subs.txt>
set -u
IP="${1:?origin ip}"; SUBS="${2:?subdomain list}"
UA="Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
OUT="vhost_ct.tsv"; : > "$OUT"

while read -r host; do
  [ -z "$host" ] && continue
  hdr=$(curl -sk --tls-max 1.2 --noproxy '*' -A "$UA" -m 10 \
        -D - -o /dev/null "https://${IP}/" -H "Host: ${host}" 2>/dev/null)
  code=$(printf '%s' "$hdr" | awk 'NR==1{print $2}')
  loc=$(printf '%s' "$hdr"   | tr -d '\r' | awk -F': ' 'tolower($1)=="location"{print $2}')
  www=$(printf '%s' "$hdr"   | tr -d '\r' | awk -F': ' 'tolower($1)=="www-authenticate"{print $2}')
  srv=$(printf '%s' "$hdr"   | tr -d '\r' | awk -F': ' 'tolower($1)=="server"{print $2}')
  [ -z "$code" ] && continue
  printf '%s\t%s\t%s\t%s\t%s\n' "$host" "$code" "$loc" "$www" "$srv" | tee -a "$OUT"
done < "$SUBS"

echo "---- 命中分类 ----"
awk -F'\t' '$2=="302"||$2=="301"||$2=="401"' "$OUT"
```

### 登录页跟进（对 302→/login 的 vhost）
```bash
curl -sk --tls-max 1.2 --noproxy '*' -c jar.txt "https://<IP>/login" -H "Host: ${host}" -o login.html
grep -oE '<title>[^<]*</title>|action="[^"]*"|name="[^"]*"' login.html
```

## 判据（三态分类）
| 回显 | 含义 | 后续动作 |
|---|---|---|
| `302` + `Location: /login` | 独立登录态后台（非主站发卡程序） | 抓 /login 的 title/表单字段，做少量默认口令验证 |
| `401` + `WWW-Authenticate: Basic realm="xxx"` | Basic 认证运维面 | realm 值做指纹；跑 3～5 组默认口令定性，不做字典 |
| `401` + JSON `{"success":false,...}` + `x-powered-by: PHP/x.y` | 内部 JSON API | 与已知端口/指纹归并，找未授权方法 |
| `200` 且与主站 HTML hash 相同 | CDN 默认站/回落到主站 | 排除，不算命中 |

口令验证的回显判据：
- 回显「用户名或密码错误」/ `Invalid credentials` → 接口真实生效，口令未命中（结论 = 暴露成立、凭据待定）。
- 回显 `500` / `404` / 空白 → 大概率字段名或路径猜错，先回头读表单。

## 失败时的常见原因
1. **TLS 握手 internal error**：源站 Caddy 不认 TLS1.3 的某种 ClientHello，加 `--tls-max 1.2`。
2. **所有 Host 都返回同一个页面**：源站是默认 vhost 回落（catch-all），说明该子域没在这台机器上，或流量其实走了 CDN。
3. **302/401 只在子域名上出现、用 IP+Host 复现不了**：DNS 走了 CDN，需先拿真实源站 IP。
4. **本机代理未关**：请求落到代理边缘，Host 头被忽略，判据全部失真。
5. **误判 200**：先取主站首页 hash 做对照，避免把回落页当成独立站点。

## 观测到的指纹（同类目标可直接对照）
- Flask 自研管理中心：`<title>幽灵集团</title>`、副标题「剪贴板幽灵 · 管理中心」、`<form method="POST" action="/login">` 含 `username`/`password`，CSP/HSTS 头齐全，TLS 证书为 LE、CN=该子域。
- Basic 运维面：`WWW-Authenticate: Basic realm="dash-nodes"`，`server: nginx`。
- 同源 PHP JSON API：`401` 42B `{"success":false,"message":"认证失败"}`、`x-powered-by: PHP/8.4.16`、`access-control-allow-origin: *`，与源站 8080 端口 API 同指纹。