# 一、判断目标是否落在 CloudFront 分发上（零凭据）
#   线索：任意子域 CNAME 里有 *.cloudfront.net；或直接扫历史边缘 IP 的 443。
#   CloudFront 边缘按 SNI/Host 选分发，因此一个边缘 IP 上可承载大量客户分发。

EDGE=52.85.193.36        # 任一 CloudFront 边缘 IPv4
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'

# 二、阴性基线：未被任何分发配置的 Host
curl -sS --noproxy '*' -4 -A "$UA" \
  --resolve zzq7f3a1c9e2.<brand>.com:443:$EDGE \
  https://zzq7f3a1c9e2.<brand>.com/
# → curl: (35) TLS connect error: ssl/tls alert handshake failure
#   说明 CloudFront 没有匹配该 SNI 的分发（对照必需，否则无法区分"边缘可达"与"分发命中"）

# 三、命中：dev 主机仍是某分发的 Alternate Domain
curl -sS --noproxy '*' -4 -A "$UA" -D - \
  --resolve dev-www.<brand>.com:443:$EDGE \
  https://dev-www.<brand>.com/ | head -40
# → HTTP/2 200
#   content-length: 7261
#   x-cache: Miss from cloudfront
#   via: 1.1 <dist-id>.cloudfront.net (CloudFront)
#   set-cookie: <SESSID>=...; domain=.dev-www.<brand>.com
#   正文 title=OffGamers Online Game Store - Vue，静态资源 assetsvue20260915114211
#   （生产同站为 assetsvue20261029110323 → dev 构建与 prod 不同，可用来确认打到的是 dev）

# 四、对照：同一主机走公网 DNS（新边缘，如 Akamai）
curl -sS --noproxy '*' -4 -A "$UA" -D - https://dev-www.<brand>.com/
# → HTTP/2 403
#   content-length: 379
#   <TITLE>Access Denied</TITLE>

# 五、另一套 dev 站点（Yii2 advanced 模板）同样经边缘可达
curl -sS --noproxy '*' -4 -A "$UA" \
  --resolve dev-payment-guide.<brand>.com:443:$EDGE \
  https://dev-payment-guide.<brand>.com/ -o /dev/null \
  -w '%{http_code} %{size_download}\n'
# → 200 58548
#   Set-Cookie: advanced-frontend=...; _csrf-frontend=...
#   title=Home Page - OffGamers Payment Guide，asset20241004（prod=asset20251024）

# 六、DNS 已撤（NXDOMAIN）但分发还在的情况
dig +short dev-corp.<brand>.com
# → （空，NXDOMAIN）
curl -sS --noproxy '*' -4 -A "$UA" \
  --resolve dev-corp.<brand>.com:443:$EDGE \
  https://dev-corp.<brand>.com/ -o /dev/null \
  -w '%{http_code} %{size_download} %{content_type}\n'
# → 200 120670 text/html
#   响应头 server: AmazonS3
#   说明该 Host 仍在分发 Alternate Domain 里，只是 DNS 侧被撤了记录

# 七、批量判定（TLS 握手 oracle，193 个候选 Host 量级足够）
python3 - <<'PY'
import socket, ssl
EDGE = ("52.85.193.36", 443)
ctx = ssl.create_default_context()
ctx.check_hostname = False
ctx.verify_mode = ssl.CERT_NONE
for host in (l.strip() for l in open("hosts.txt") if l.strip()):
    try:
        s = ctx.wrap_socket(socket.create_connection(EDGE, timeout=4), server_hostname=host)
        s.close()
        print("HIT ", host)
    except Exception as e:
        print("miss", host, type(e).__name__)
PY

# 八、结论口径
#  - 命中 200 且 x-cache/via 是 cloudfront → 该 dev 主机经旧分发对公网开放
#  - 同主机走公网 403 → 运营方对 dev 的访问限制被绕过
#  - 别在公网 DNS 侧测完就下"不可达"结论