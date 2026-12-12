#!/usr/bin/env bash
# 阿里云 DDoS（高防）前置站点 —— 源站 IP 直连验证
# 判据核心：保持 SNI+Host=目标生产域名，连接指向源站 IP，取回正文与经高防取回的正文 md5 一致
#
# 前置条件：
#   - 目标域名解析到 *aliyunddos*.com 的 CNAME（说明前面有阿里云 DDoS 高防）
#   - 能拿到候选源站 IP（常见来源：同组织的 staging/beta 子域直接解析、历史 DNS、rapiddns 同 IP 反查、证书 SAN）
#   - 出口能直连该 IP:443；无需任何凭据/会话
set -u
DOMAIN="${DOMAIN:-events.eudemons.com}"
ORIGIN_IP="${ORIGIN_IP:-47.90.174.157}"
PATHX="${PATHX:-/eudprofile/}"
UA="${ARTEX_UA:-Mozilla/5.0}"
CURL="curl -sS --noproxy '*' -A $UA --max-time 25"

echo "== 1) DNS：确认前置是高防，并找源站线索 =="
nslookup "$DOMAIN"
# 期望：canonical name = <xxx>.aliyunddos00NN.com; Address: <边缘IP>
# 对照观察同组织其它子域（如 staging/beta）的 A 记录是否直接指向某公网 IP —— 那就是源站候选
nslookup "events-beta.$DOMAIN" 2>/dev/null || true

echo "== 2) 经高防取基线页（作为 md5 对照） =="
$CURL "https://$DOMAIN$PATHX" -o cdn.html -w 'cdn: %{http_code} %{size_download} remote=%{remote_ip}\n'
md5sum cdn.html

echo "== 3) 直连源站 IP：--connect-to 保持 URL/SNI=生产域名 =="
$CURL --connect-to "$DOMAIN:443:$ORIGIN_IP:443" "https://$DOMAIN$PATHX" \
      -D direct.hdr -o direct.html -w 'direct: %{http_code} %{size_download} remote=%{remote_ip}\n'
md5sum direct.html
# 期望响应头：Server: nginx、X-Nd-Cache: 176、Set-Cookie: PHPSESSID=...
# 判据：direct.html 与 cdn.html 的 md5 完全相同 ⇒ 直连打到的就是该生产应用的源站，绕过成立

echo "== 4) vhost 分发对照（证明是源站而非泛域名 CDN 节点） =="
$CURL --connect-to "$DOMAIN:443:$ORIGIN_IP:443" -H "Host: events-beta.eudemons.com" \
      "https://$DOMAIN$PATHX" -o /dev/null -w 'staging-vhost: %{http_code} %{size_download}\n'
# 本次：403 / 548（nginx 默认 403）

$CURL --connect-to "$DOMAIN:443:$ORIGIN_IP:443" "https://$DOMAIN/" -o /dev/null -w 'root: %{http_code} %{size_download}\n'
# 本次：403 / 548 —— 与经高防访问根路径一致，属源站 nginx 自身策略，不是打不通

echo "== 5) 边界（定级用，只读探测，勿写入） =="
for m in PUT DELETE TRACE; do
  $CURL -o /dev/null -X "$m" --data 'pax' --connect-to "$DOMAIN:443:$ORIGIN_IP:443" \
        "https://$DOMAIN/pax_probe.txt" -w "$m %{http_code}\n"
done
# 若写面全 405、仅有公开静态/接口页可读 ⇒ low
