#!/usr/bin/env bash
# 判定 red.texexp.com 域选择器与 blacklist 的匹配维度（只读优先，写入用自造 v4 UUID）
set -u
B=https://red.texexp.com
U=$(python3 -c 'import uuid;print(uuid.uuid4())')
echo "UUID=$U"
echo '--- 1. 基线'
curl -sk --noproxy '*' "$B/api/v2/domains?country=cn&userId=$U"; echo
echo '--- 2. 快速判别非 UUID userId 不生效'
curl -sk --noproxy '*' "$B/api/v2/domains?country=cn&userId=zz-probe"; echo
echo '--- 3. 写 cn 默认域 uuid'
curl -sk --noproxy '*' -X POST "$B/api/v2/blacklist" -H 'Content-Type: application/json' \
  -d "{\"userId\":\"$U\",\"skipId\":\"ed293240-a6bc-40cd-903f-8096c6c2a8f2\"}"; echo
sleep 8
echo '--- 4. 回读 blacklist / domains'
curl -sk --noproxy '*' "$B/api/v2/blacklist?userId=$U"; echo
curl -sk --noproxy '*' "$B/api/v2/domains?country=cn&userId=$U"; echo