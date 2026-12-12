#!/usr/bin/env bash
# Cloudflare 源站真实 IP 定位 + 无回源白名单判定（通用模板）
# 用法: bash cf_origin_ip_exposure.sh <domain> <origin_ip>
# 前置: 能出网；全程 --noproxy '*'（走代理=假阴性）；零凭据只读
set -u
D=${1:?domain}
IP=${2:?origin_ip}
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
C="curl -sk --noproxy '*' -A $UA --max-time 15"

echo "== 0) 源站定位（两条独立来源交叉，不要只信一条）=="
echo "# a. FOFA: cert=\"$D\" / cert=\"*.$D\"，取 443 上持有该证书的非 CF anycast 段 IP"
echo "# b. crt.sh / certspotter 证书透明日志 + 候选 IP 的 443 证书 SAN 比对"
echo "# 注意：104.x / 172.6x / 188.x 等 CF 段不是源站；源站通常在云厂商单体 IP 段"

echo "== 1) 源站确权：CF Origin CA 证书 = 该域 CF 账号持有者签发 = 源站本体 =="
echo | openssl s_client -connect "$IP:443" -servername "www.$D" 2>/dev/null \
  | openssl x509 -noout -subject -issuer -dates -ext subjectAltName
# 命中:
#   subject=O=CloudFlare, Inc., OU=CloudFlare Origin CA, CN=CloudFlare Origin Certificate
#   issuer=... CloudFlare Origin SSL Certificate Authority
#   SAN=DNS:*.<domain>, DNS:<domain>
#   有效期可长达 15 年（Origin CA 特征）
# 反证: Let's Encrypt / DigiCert 证书不能单独证明源站归属（任何 CDN 边缘都有）

echo "== 2) 无回源白名单：任意公网来源直连 443/80 =="
$C -D - "https://$IP/" -o /dev/null
$C -D - "http://$IP/"  -o /dev/null
# 命中: 404 + server: nginx/... + 自定义头（如 x-edge-request-id），且无 cf-ray / cf-cache-status
# 80 常见 301 -> https://<IP>/
# 阴性: 403 / RST / 连接超时 = 存在 allowlist（CF 官方建议只放行 CF 回源段）

echo "== 3) 边缘基线 vs 源站同构对照（证明保护层只在边缘）=="
$C -D - -o /dev/null "https://$D/"      # 走 CF：server: cloudflare
$C -D - "https://$IP/" -o /dev/null      # 源站原生：server: nginx/...
# 若边缘 404 与源站 404 的 body 长度、nginx 版本、自定义头完全同构 → 流量确实回落到该源站

echo "== 4) vhost 面穷举（决定直连收益，别夸大）=="
for h in "$D" "www.$D" "api.$D" "manage.$D" "random.$D" localhost 127.0.0.1 web backend app; do
  $C --resolve "www.$D:443:$IP" "https://www.$D/" -H "Host: $h" \
     -o /dev/null -w "$h %{http_code} %{size_download}\n"
done
for p in / /login /admin /dashboard /api/ /health /favicon.ico; do
  $C --resolve "www.$D:443:$IP" "https://www.$D$p" -o /dev/null -w "$p %{http_code} %{size_download}\n"
done
# 全 404 同字节 = 源站只有默认 vhost，直连绕过拿不到业务面
# 附: 伪造 CF-Connecting-IP / CF-IPCountry / CF-Visitor / X-Forwarded-For 仍 404

echo "== 5) 端口面（FOFA 历史端口不可信）=="
if command -v naabu >/dev/null; then naabu -host "$IP" -p - -silent; else
  for p in 80 443 8888 9001; do (echo >/dev/tcp/$IP/$p) >/dev/null 2>&1 && echo "$p open" || echo "$p closed"; done
fi

# ============================================================
# 补充实测：task#213 / finding 2425（2026-11-11 22:05–22:17 UTC）
# 同一源站更深一层的「可直连但零可利用面」负向收口
# ============================================================
#
# A. vhost 维穷举 —— 192 个 Host，决定性否证
#    候选 = 100+ 前缀猜测（www/api/pay/manage/mail/admin/app/store/shop/cdn/static/img/assets/
#    upload/backend/internal/intranet/gw/gateway/proxy/lb/origin/node1/node2/web/svc/console/
#    dashboard/panel/ops/openapi/v1/v2/test/dev/staging/uat/pre/prod/beta/demo/sandbox/crm/erp/oa/
#    sso/auth/login/account/user/order/orders/payment/checkout/cashier/merchant/settle/recon/report/
#    finance/fund/withdraw/payout/db/mysql/redis/mongo/es/kibana/grafana/prometheus/jenkins/git/gitlab/
#    harbor/registry/k8s/rancher/zabbix/nacos/consul/etcd/config/log/logs/ws/push/sms/smtp/webmail/
#    bak/backup/vpn/bastion/jump）+ 同主体其它品牌域 + localhost/127.0.0.1/default/_
#    结果：total hosts 192 / non-404 = 空 / 404 count 192 / distribution = ('HTTP/1.1 404 Not Found', 162) × 192
#
#    ⚠ 同一源站在不同轮次默认 404 体长不同（finding 2243 轮 564B，finding 2425 轮 162B）。
#      判据要用「全部同字节 + 无业务特征（无 Set-Cookie / 无跳转 / 无表单）」，
#      不要写死 162 或 564，否则跨构建复用会误判。
#
# B. 路径维 + 绕过变体（16 种，零差异）
#    / /zh/ /zh/manage/ /api/auth/session/ /api/orders/ /api/site/announcement/ /health /login
#    /manage/ /.well-known/cloudflare-access-protected-resource/ /payment/checkout/test/
#    /nginx_status /status //api/orders/ + POST /api/orders/  → 全部 404/162
#    Host 尾点/大写/带端口/纯 IP → 404/162；无 Host → 400/166
#    X-Forwarded-Host / X-Original-URL / X-Rewrite-URL → 404/162
#    完整伪造 CF 回源头（CF-Connecting-IP + CF-IPCountry + CF-Ray + CF-Visitor + XFF）→ 404/162
#    HTTP/1.0 → 404/162；SNI=apex / 无 SNI / SNI=IP → 均 404/162
#    absolute-form GET http://example.com/ → 404/162（不解析代理请求）
#    CONNECT example.com:443 → 400/166；OPTIONS * → 400/166（不是开放代理 / SSRF 跳板）
#
# C. ⚠⚠「curl -x 出现成功回显」是最危险的假阳性（务必先读）
#    用 curl -x https://<origin>:443 曾三次出现互不相同的「成功回显」：
#    外站真实页 / 跳转页 / Next.js 错误页 / 后台登录页 —— 看似开放代理。
#    但：raw socket 直发 absolute-form 与 CONNECT 分别落回目标自身 404/400；
#        env -i 清环境后 curl -k --proxy 直接 EXIT=60 无响应。
#    ⇒ 三次回显是本机 mitmproxy（127.0.0.1:8788 与 CURL_CA_BUNDLE）造成的链路串台，非目标行为。
#    **判开放代理只能用 raw socket，不能用 curl -x。**
#
# D. 端口面
#    56 个常见端口定向探测 → OPEN: [80, 443]，其余 refused：
#    21/22/25/110/143/465/587/993/995/2375/2376/3000/3306/4000/5000/5432/5900/6379/7001/
#    8000-8090/8181/8443/8848/8888/9000-9002/9080/9090/9091/9200/9300/10000/10443/11211/
#    18080/22222/27017
#    全量 1-65535 在预算内未跑完（naabu -p - 120s 超时无输出），如实标注未穷尽。
#
# E. 源站反扫描节律（工程要点）
#    6 线程并发对 20 个不同 SNI 做 TLS 握手 → 20/20 TimeoutError；
#    同主机串行逐条 → 全部正常返回。源站对同源高频建连丢包。
#    ⇒ 探测必须串行，否则会把「限速丢包」误判成「端口关闭 / 服务消失」。
#
# F. 结论（本条实际价值）
#    成立：源站本体确权、80/443 公网直连、无回源 allowlist、可完全跳过 CF WAF/速率/Bot/Access。
#    不成立：绕过边缘后无任何可利用面 —— 无业务 server block、无上传点、无可写路径、
#            无管理接口、无数据库/中间件端口 ⇒ 拿不到入口/凭据/会话/服务器权限。
#    ⇒ medium 定级的是「配置暴露 + 防护层可被绕过的事实」，不是「可直接入侵」。
#
# G. 顺带测绘出的真实业务落点（比漏洞本身更值钱）
#    - 边缘：www.<domain> → 301 /zh/（server: cloudflare），业务真身在边缘承载。
#    - 非 CF 直连的四品牌共用后端：<backend_ip>（品牌域 www/api/apex 均解析到此）——
#      订单/兑换/用户域最可能在这里，且不经 Cloudflare。
#    - 198 个候选子域解析：153 条全落 CF anycast（泛解析，无子域泄露源站）；
#      0 条解析回源站 IP（源站仅证书反查可得）。
#    - MX = route1-3.mx.cloudflare.net（Email Routing），NS = *.ns.cloudflare.com。