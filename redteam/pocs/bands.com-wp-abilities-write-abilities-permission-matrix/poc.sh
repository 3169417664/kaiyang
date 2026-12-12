#!/bin/bash
# bands.com 写 ability 判权矩阵（2026-11-12 实测，全阴性封板）
UA="${ARTEX_UA:-Mozilla/5.0}"; S=https://www.bands.com; B=https://www.bands.com
U='bands-pentest-20261110'; P='Str0ngPass!2026'
rm -f ck.txt
curl -sS -m 40 --http1.1 -A "$UA" -c ck.txt -o /dev/null "$S/wp-login.php"; sleep 4
curl -sS -m 40 --http1.1 -A "$UA" -b ck.txt -c ck.txt -o /dev/null \
  --data-urlencode "log=$U" --data-urlencode "pwd=$P" \
  --data "wp-submit=Log+In&redirect_to=$S/wp-admin/&testcookie=1" "$S/wp-login.php"; sleep 4
curl -sS -m 40 --http1.1 -A "$UA" -b ck.txt -o prof.html "$S/wp-admin/profile.php"
N=$(python3 -c 'import re;h=open("prof.html",errors="ignore").read();m=re.search(r"wpApiSettings\s*=\s*\{[^}]*\}",h);print(re.search(r"\"nonce\":\"([0-9a-f]+)\"",m.group(0)).group(1))')
run="$B/wp-json/wp-abilities/v1/abilities"
req(){ l=$1; shift; curl -sS -m 45 --http1.1 -A "$UA" "$@" -o "$l.b" -w "$l http=%{http_code} " ; grep -o '"code":"[^"]*"' "$l.b"|head -1; sleep 4; }
J='Content-Type: application/json'
req pos  -b ck.txt -H "X-WP-Nonce: $N" "$run/core/get-user-info/run"
req neg  -b ck.txt -H "X-WP-Nonce: $N" -H "$J" -X POST --data '{"input":{}}' "$run/zz-no-such/run"
req yo_a -H "$J" -X POST --data '{"input":{"post_id":999999999}}' "$run/yoast-seo/update-post-seo-data/run"
req yo_s -b ck.txt -H "X-WP-Nonce: $N" -H "$J" -X POST --data '{"input":{"post_id":999999999}}' "$run/yoast-seo/update-post-seo-data/run"
req up_a -H "$J" -X POST --data '{"input":{"id":999999999}}' "$run/jetpack-forms/update-response/run"
req up_s -b ck.txt -H "X-WP-Nonce: $N" -H "$J" -X POST --data '{"input":{"id":999999999}}' "$run/jetpack-forms/update-response/run"
req bu_a -H "$J" -X POST --data '{"input":{"action":"mark_as_spam","ids":[999999999]}}' "$run/jetpack-forms/bulk-update-responses/run"
req bu_s -b ck.txt -H "X-WP-Nonce: $N" -H "$J" -X POST --data '{"input":{"action":"mark_as_spam","ids":[999999999]}}' "$run/jetpack-forms/bulk-update-responses/run"
req de_a -X DELETE "$run/jetpack-forms/delete-form/run?input%5Bid%5D=999999999"
req de_s -b ck.txt -H "X-WP-Nonce: $N" -X DELETE "$run/jetpack-forms/delete-form/run?input%5Bid%5D=999999999"
# create-form 只测校验层：两态均 400 title required；schema-valid 会真实建表单，勿在真实资产上投
# 实测：pos=200 id=26；neg=404 rest_ability_not_found；yo/up/bu/de 匿名 401、订阅者 403 rest_ability_cannot_execute
