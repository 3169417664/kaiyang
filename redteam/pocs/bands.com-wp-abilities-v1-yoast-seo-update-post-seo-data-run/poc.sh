#!/bin/bash
# bands.com wp-abilities/v1 yoast-seo 写 ability 判权（阴性收口版，2026-11-12 修正版）
UA="${ARTEX_UA:-Mozilla/5.0}"
T=https://www.bands.com
umask 077
printf 'user = "%s:%s"\n' 'bands-pentest-20261110' 'APP_PASSWORD' > .curlrc_basic   # subscriber id=26
RUN="$T/wp-json/wp-abilities/v1/abilities/yoast-seo/update-post-seo-data/run"
NEG="$T/wp-json/wp-abilities/v1/abilities/zz-no-such/run"
BODY='{"input":{"post_id":999999999}}'
req(){ l=$1; shift; curl -sS -m 45 --http1.1 -A "$UA" -o "$l.body" -w "$l %{http_code}\n" "$@"; sleep 5; }

# 0) route inventory（ability 名不在索引里）
req idx "$T/wp-json/"
grep -o 'wp-abilities[^"]\{0,100\}' idx.body | sort -u

# 1) list endpoint 需登录 → 401 rest_forbidden
req list "$T/wp-json/wp-abilities/v1/abilities"

# 2) 方法约束：写型 ability 的 GET 固定 405（假阴性，勿当权限结论）
req get_anon -G --data-urlencode "input[post_id]=999999999" "$RUN"
req get_sub  -K .curlrc_basic -G --data-urlencode "input[post_id]=999999999" "$RUN"

# 3) 权威判据：POST + application/json
req anon -H 'Content-Type: application/json' --data "$BODY" "$RUN"
req sub  -K .curlrc_basic -H 'Content-Type: application/json' --data "$BODY" "$RUN"

# 4) 负控
req neg -K .curlrc_basic -H 'Content-Type: application/json' --data "$BODY" "$NEG"

rm -f .curlrc_basic
# 实测：get_anon/get_sub 405 rest_ability_invalid_method；anon 401 / sub 403 rest_ability_cannot_execute；
# neg 404 rest_ability_not_found。
