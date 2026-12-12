# 阿里云 CDN（kunlunaq）源站 IP 暴露 → 直连绕过 CDN 通用复现步骤
# 换目标只改 D（业务域）/ SD（同主体兄弟域或任意未套 CDN 的子域）/ IP（源站）
D=example.com
SD=sibling-of-same-owner.example          # 与主站同一主体、未套 CDN 的域名
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'

## 0) 铁律：本机若挂了 HTTP/SOCKS 代理，全程 --noproxy '*'
##    否则代理会按 URL 里的主机名自己解析 → 流量回到 CDN 边缘，拿到的"直连结果"是假的。

## 1) 确认目标真的在阿里云 CDN 后（阴性基线）
dig +short CNAME $D
# 期望：$D.w.kunlunaq.com.        ← 阿里云 CDN 边缘
curl -sS -D - -o /tmp/cdn.html -A "$UA" "https://$D/?cb=1700000000"
# 期望头：server: Tengine / via: ens-cacheXX.l2us5[...] / x-cache: MISS TCP_MISS
md5sum /tmp/cdn.html

## 2) 找源站：同主体兄弟域直接 A 出 ECS IP（阿里云杭州 47.x/116.62.x/121.43.x 等段）
dig +short A $SD
# 期望：116.62.122.62 这类非 CDN 段 IP（也可用 crt.sh、FOFA cert="$D" 反查）

## 3) 证书确权：该 IP 上确实装了业务域的有效证书 → 是承载该域名的 vhost
echo | openssl s_client -connect 116.62.122.62:443 -servername $D 2>/dev/null \
  | openssl x509 -noout -subject -ext subjectAltName
# 期望：subject=CN=$D  /  X509v3 Subject Alternative Name: DNS:*.$D, DNS:$D
#      且握手输出里 Verify return code: 0 (ok)

## 4) 直连源站，取应用响应（关键一步：--resolve 把 DNS+SNI 钉死到源站 IP）
curl -sS -k --noproxy '*' --resolve $D:443:116.62.122.62 \
     -D - -o /tmp/ori.html -A "$UA" "https://$D/?cb=1700000000"
# 判据（命中即成立）：
#   HTTP/2 200
#   server: nginx/1.26.3          ← 真实源站 server，不是 Tengine
#   x-mzz-release: 42fe2cf3...    ← 应用自己的发布号（各站不同，用来看"同一发布"）
#   响应中【没有】via / x-cache / eagleid / acw_tc 等任何 CDN/WAF 头

## 5) 定同一应用：直连正文与 CDN 正文必须字节一致
md5sum /tmp/cdn.html /tmp/ori.html
# 期望：两行 md5 完全相同（本次 423746 字节，f1144f91ed003d2d4b776c5d6db6d885）

## 6) 负向校准（别把暴露夸大成沦陷）
for p in docs openapi.json admin api/admin; do
  printf '%-16s %s\n' "$p" "$(curl -sS -k --noproxy '*' --resolve $D:443:116.62.122.62 \
      -o /dev/null -w '%{http_code}' "https://$D/$p")"
done
# 若全 404 且与经 CDN 访问一致 → 仅 CDN 防护绕过 + 源站直接暴露（medium），
# 不构成未授权后台/调试接口暴露，报告按实写。

# ── 常见失败原因 ────────────────────────────────────────────────
# · curl 走了系统代理 → 结果其实是 CDN 边缘，看似"绕过成功"实为假阳性：加 --noproxy '*'。
# · 忘记 --resolve 或用了 -H "Host:" 但 HTTPS 直连 IP → SNI 不对，源站回默认 vhost/400/421。
# · 源站有回源白名单（只放行阿里云 CDN 回源段）→ 直连 403/超时，此时本条不成立。
# · 证书 I/O error / 000：换 --http1.1 或确认 443 真的开放（可能只开了 80）。
# · 兄弟域 A 记录被 CDN 的"同主体加速"覆盖 → 改用 crt.sh/FOFA cert 反查历史 IP。
# · 请求限速：对生产源站串行 ≥2s，只做只读 GET，别压测。