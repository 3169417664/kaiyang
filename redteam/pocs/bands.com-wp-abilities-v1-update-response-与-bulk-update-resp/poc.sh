#!/bin/bash
# bands.com wp-abilities/v1 写 ability 权限门判定（阴性收口版）
UA="${ARTEX_UA:-Mozilla/5.0}"
T=https://www.bands.com
umask 077
printf 'user = "%s:%s"\n' 'USER' 'APP_PASSWORD' > .curlrc_basic   # wp application password, subscriber
req(){ l=$1; shift; curl -sS -m 45 -k --http1.1 -A "$UA" -o "$l.body" -w "$l %{http_code}\n" "$@"; sleep 4; }

req me -K .curlrc_basic "$T/wp-json/wp/v2/users/me"
# update-response: synthetic id=0, zero side effect
req anon_upd -H "Content-Type: application/json" --data '{"input":{"id":0,"is_unread":true}}' \
  "$T/wp-json/wp-abilities/v1/abilities/jetpack-forms/update-response/run"
req sub_upd -K .curlrc_basic -H "Content-Type: application/json" --data '{"input":{"id":0,"is_unread":true}}' \
  "$T/wp-json/wp-abilities/v1/abilities/jetpack-forms/update-response/run"
# bulk-update-responses: legal enum + synthetic id
req anon_bulk -H "Content-Type: application/json" --data '{"input":{"action":"mark_as_not_spam","ids":[0]}}' \
  "$T/wp-json/wp-abilities/v1/abilities/jetpack-forms/bulk-update-responses/run"
req sub_bulk -K .curlrc_basic -H "Content-Type: application/json" --data '{"input":{"action":"mark_as_not_spam","ids":[0]}}' \
  "$T/wp-json/wp-abilities/v1/abilities/jetpack-forms/bulk-update-responses/run"
# positive control (known gated write ability, schema-valid {} -> permission runs)
req sub_yoast -K .curlrc_basic -H "Content-Type: application/json" --data '{"input":{}}' \
  "$T/wp-json/wp-abilities/v1/abilities/yoast-seo/update-post-seo-data/run"
# negative control (no such ability)
req sub_neg -K .curlrc_basic -H "Content-Type: application/json" --data '{"input":{}}' \
  "$T/wp-json/wp-abilities/v1/abilities/core/nope-does-not-exist/run"
rm -f .curlrc_basic
# 观察结果(2026-11-12)：anon_upd 401 / sub_upd 403 / anon_bulk 401 / sub_bulk 403，均 rest_ability_cannot_execute；
# sub_yoast 403（permission 在 input 校验后生效）；sub_neg 404 rest_ability_not_found。
