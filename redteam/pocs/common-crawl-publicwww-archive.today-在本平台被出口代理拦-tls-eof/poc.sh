#!/usr/bin/env bash
# 示例：直连查 Common Crawl 某索引是否收录域名
U="$ARTEX_UA"
for idx in CC-MAIN-2026-43 CC-MAIN-2026-30 CC-MAIN-2026-25; do
  for h in EXAMPLE.com sub.EXAMPLE.com; do
    echo "== $idx $h"
    curl -sS -m 45 --noproxy '*' -A "$U" \
      "https://index.commoncrawl.org/${idx}-index?url=${h}&output=json" \
      -w " |HTTP%{http_code}\n" | head -c 300
    sleep 2
  done
done
# publicwww（需 JS 挑战）：
# google-chrome --headless=new --no-sandbox --no-proxy-server \
#   --host-resolver-rules="MAP publicwww.com 168.144.6.204" \
#   --virtual-time-budget=25000 --user-agent="$U" --dump-dom "https://publicwww.com/websites/EXAMPLE.com/"