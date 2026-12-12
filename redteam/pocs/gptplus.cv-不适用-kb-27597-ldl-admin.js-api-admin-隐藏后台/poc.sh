#!/bin/bash
# gptplus.cv 隐藏后台面 基线与判死（40 发内，串行 ≥3.5s，零 Cookie）
T=https://gptplus.cv
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
probe(){ printf '%-24s ' "$1"; curl -4 -sk --noproxy '*' -A "$UA" -m 25 -o /tmp/p.bin \
  -D /tmp/p.hdr -w '%{http_code}|%{size_download}|%{content_type}|' "$T$1"; \
  sha256sum /tmp/p.bin|cut -c1-16; }

# 三基线：SPA 兜底 18154B sha469ee135 / BFF 兜底 404-13B sha7d04f743 / health 200-72B
probe "/zz-$RANDOM$RANDOM"
probe "/api/__nope__$RANDOM"
probe "/api/health"
probe "/robots.txt"     # 2746B = 纯 Cloudflare 托管，无 /ldl、无 /api/

for p in /ldl /ldl/ /ldl/login /admin.js /ldl.js /manage.js /panel.js /console.js \
         /api/admin.js /assets/admin.js /packs/admin.js /static/admin.js \
         /admin/index.html /manage /backend /console /panel \
         /api/admin /api/admin/login /api/admin/orders /api/internal/health /api/bff/health \
         /packs/ /uploads/ /dist/ ; do
  probe "$p"; sleep 3.5
done
# 判读：200+18154+sha469ee135=未配置；404+18154+同sha=静态不存在；
#      404+13B+sha7d04f743=Node BFF 无此路由；301+162+set-cookie server_name_session=已到 BFF 需去斜杠