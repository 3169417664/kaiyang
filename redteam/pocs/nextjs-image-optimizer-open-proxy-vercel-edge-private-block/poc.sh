#!/usr/bin/env bash
# Next.js /_next/image：开放代理成立 / 内网被边缘层拦死 的判别脚本
# 前置：目标为 Next.js 站且 /_next/image 匿名可达；零凭据；curl -sk --noproxy '*' 直连；
#       每次带随机 _r 参数（否则会命中边缘缓存拿到旧内容）
set -u
T="${T:-https://app.dzap.io}"
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
enc(){ python3 -c 'import sys,urllib.parse;print(urllib.parse.quote(sys.argv[1],safe=""))' "$1"; }
IMG(){ # $1=tag $2=raw url
  curl -sS -k --noproxy '*' -A "$UA" -m 20 -D "$1.hdr" -o "$1.bin" \
    -w "$(printf '%-14s')%{http_code} %{size_download}B %{time_total}s\n" \
    "$T/_next/image?url=$(enc "$2")&w=64&q=75"
  grep -iE '^(content-type|x-vercel-cache|x-vercel-cache-error)' "$1.hdr" | tr -d '\r' | paste -sd' '
  head -c 4 "$1.bin" | xxd | head -1
}

echo '== [1] 阳性：任意外部图片域都被代取（remotePatterns 未收紧） =='
IMG a_png "https://httpbin.org/image/png?_r=$RANDOM"
IMG b_jpg "https://httpbin.org/image/jpeg?_r=$RANDOM"
IMG c_ico "https://github.com/favicon.ico?_r=$RANDOM"
IMG d_cf  "https://www.cloudflare.com/favicon.ico?_r=$RANDOM"
IMG e_ip  "https://1.1.1.1/favicon.ico?_r=$RANDOM"            # IP 字面量是否放行
IMG f_prt "https://httpbin.org:443/image/png?_r=$RANDOM"      # 非标端口写法是否放行
# 判据：200 + image/* + 魔数（89504e47 PNG / ffd8ff JPEG / 00000100 ICO）
#       ⇒ 开放代理成立（可隐藏真实请求源、可滥用该站出口）

echo '== [2] 边界：非图片响应拿不到 body =='
IMG g_html "https://httpbin.org/html?_r=$RANDOM"
# 判据：400 + INVALID_IMAGE_OPTIMIZE_REQUEST（响应体被丢弃）⇒ 不是任意文件读/数据外带

echo '== [3] 阴性：私网/回环/变形 IP/云元数据（本组全 400 = 边缘预校验，不是连接失败） =='
for u in \
  'http://127.0.0.1:3000/x.png' 'http://127.0.0.1:80/x.png' 'http://127.0.0.1:443/x.png' \
  'http://127.0.0.1:1/x.png' 'http://localhost/x.png' \
  'http://127.0.0.1.nip.io:3000/x.png' 'http://[::1]/x.png' \
  'http://2130706433/x.png' 'http://0177.0.0.1/x.png' \
  'http://169.254.169.254/latest/meta-data/'; do
  IMG "neg_$(echo "$u" | md5sum | cut -c1-6)" "$u"
done
# 判据：全部同一错误码 + 同一耗时（无端口开放/关闭二分、无网段差异）
#       ⇒ 边缘层预校验直接拒绝，不存在内网端口 oracle

echo '== [4] 重定向跟随入内网 =='
IMG r_loop "https://httpbin.org/redirect-to?url=http%3A%2F%2F127.0.0.1%3A3000%2F&_r=$RANDOM"
IMG r_imds "https://httpbin.org/redirect-to?url=http%3A%2F%2F169.254.169.254%2Flatest%2Fmeta-data%2F&_r=$RANDOM"
# 本次：502 + OPTIMIZED_EXTERNAL_IMAGE_REQUEST_UNAUTHORIZED（2.6–3.3s）

echo '== [5] 同组织对照：同接口在别的部署是否也放开 =='
# 本次 www.<主域> 对所有外部 URL（含自身 og-image）均 400 → 只有 app 侧 remotePatterns 未收紧
# 换站时同法做一次，避免把"某一次构建没配好"当成组织级问题

echo '== [6] 缓存对照（排除 CDN 命中旧内容） =='
# 同一随机 URL 首请求 x-vercel-cache: MISS；
# 换 Cookie / Authorization 再请求 → HIT 且字节一致
# ⇒ 缓存键不含 Cookie/Authorization，内容确由优化器现取，不是别人早前取过的缓存

echo '== [7] 结论模板 =='
# A) 阳性全绿 + 阴性全 400 且同码同耗  →  仅开放代理（medium），不入内网
# B) 阳性全绿 + 127.0.0.1 开/闭端口出现码或耗时二分  →  内网端口 oracle（参考 kb#857）
# C) 任意外部 URL 均 400 "url parameter is not allowed"  →  remotePatterns 已锁死，本条不成立
#       （参考 kb#1032 / kb#27923 的阴性判据）
# 常见假阴性：走了 mitm 代理全超时；只测单域被缓存命中；用非图片 URL 当阳性对照。