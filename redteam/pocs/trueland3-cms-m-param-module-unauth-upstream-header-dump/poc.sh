#!/usr/bin/env bash
# TrueLand3 站群 CMS：?m=<module> 模块未授权把内层 openresty 原始响应头当正文回显
#   入口: /?m=job   （实测唯一裸吐头的模块；?m=index 等返回正常 HTML）
#   只做指纹：拿到 Server / X-Support-By / CSP / X-Expires-Time，不涉及数据读取
#
# 用法: T=https://<TARGET_HOST> bash repro.sh
# 注意: 挂代理时必须 --noproxy '*'，否则代理页会造成假 200 与"每次都不一样"的假 SSRF

set -u
T="${T:-https://<TARGET_HOST>}"
UA="${ARTEX_UA:-Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36}"

echo "=== [1] 一发定性：/?m=job ==="
curl -sk --noproxy '*' -A "$UA" -H 'Accept: */*' \
     -D ./m_job_hdr.txt -o ./m_job_body.txt \
     -w 'code=%{http_code} size=%{size_download} ct=%{content_type}\n' \
     "$T/?m=job"

echo "--- 正文前 400 字节（应含 HTTP/1.1 200 OK / Server: openresty / X-Support-By）---"
head -c 400 ./m_job_body.txt; echo

echo
echo "=== [2] 正负控：其它模块必须是正常 HTML ==="
for m in index news list show about contact product case down joblist search; do
  printf 'm=%-10s ' "$m"
  curl -sk --noproxy '*' -A "$UA" -o "./m_$m.txt" \
       -w 'code=%{http_code} size=%{size_download} ct=%{content_type}\n' \
       "$T/?m=$m"
  printf '   first60: '; head -c 60 "./m_$m.txt" | tr -d '\r\n'; echo
done

echo
echo "=== [3] 稳定性：3 次采样（判断是模块输出还是动态代理/SSRF） ==="
for i in 1 2 3; do
  curl -sk --noproxy '*' -A "$UA" "$T/?m=job" | md5sum
done
# md5 稳定 + 内嵌 Date/PHPSESSID 不变 => 模块静态渲染结果，不是实时抓取

echo
echo "=== [4] 从命中回显里抽取情报 ==="
grep -a -E '^(HTTP/|Server|X-Support-By|X-Expires-Time|X-UA|Set-Cookie|Content-Security-Policy)' \
     ./m_job_body.txt 2>/dev/null | sed -E 's/(PHPSESSID=)[A-Za-z0-9]+/\1<REDACTED>/'
# 期望至少出现:
#   HTTP/1.1 200 OK
#   Server: openresty
#   X-Support-By: TrueLand3
#   X-Expires-Time: <yyyy-mm-dd>
#   X-UA: desktop
#   Set-Cookie: PHPSESSID=<REDACTED>; path=/

echo
echo "=== [5] 判据 ==="
cat <<'EOF'
三条同时成立才判为「模块路由未授权回显内层上游响应头」：
  a) 200 且正文非 HTML，首行是 "HTTP/1.1 200 OK" + Server/Set-Cookie 等头行；
  b) 同站其它 ?m= 模块返回正常渲染 HTML（只有该模块裸吐头 => 模块级缺陷）；
  c) 换 Host / IP 直连不设 --resolve 时行为改变（301/404/默认站）。

参考样本（实测）：
  GET /?m=job -> HTTP/1.1 200 OK
  body = 816 字节纯文本（非 HTML）
  Server: openresty
  X-Support-By: TrueLand3        <-- 产品签名，用于精确指纹
  X-Expires-Time: 2027-11-16
  X-UA: desktop
  Set-Cookie: PHPSESSID=<REDACTED>; path=/
  （含完整 CSP / 安全头）
对照: /?m=index 等 -> 正常渲染 HTML

不是 SSRF：该正文是模块自身把上游响应头当内容输出；
若多次采样 Date/会话每次都变，才需重新评估为实时代理抓取。
EOF

rm -f ./m_*.txt