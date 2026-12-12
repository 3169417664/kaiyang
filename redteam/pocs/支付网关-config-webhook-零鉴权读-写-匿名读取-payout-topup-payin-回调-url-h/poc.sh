#!/usr/bin/env bash
# payment.mozzartbet.ba /config/webhook 零鉴权读 + 按 type upsert 写
# 用法: HOST=payment.mozzartbet.ba IP=37.77.169.18 bash payment_webhook_config_unauth_rw.sh
# 默认只读；WRITE=1 才做写探针，且会自动用原值回滚。
set -u

HOST=${HOST:-payment.mozzartbet.ba}
IP=${IP:-37.77.169.18}
PROBE_URL=${PROBE_URL:-https://artex-probe.invalid/hook}
OUT=${OUT:-./webhook_probe}
mkdir -p "$OUT"

C=(curl -sk --noproxy '*' --resolve "${HOST}:443:${IP}" -m 20)
BASE="https://${HOST}"

echo "== 0) 基线对照（不存在的 path，期望 404，排除 catch-all/SPA 假 200）"
"${C[@]}" -o "$OUT/404.body" -w 'HTTP %{http_code} size=%{size_download}\n' \
  "$BASE/config/webhook/zzz-nonexistent-$(date +%s)"

echo "== 1) 匿名 GET /config/webhook（期望 200 + hooks[]）"
"${C[@]}" -o "$OUT/cfg_orig.body" -w 'HTTP %{http_code} size=%{size_download}\n' \
  "$BASE/config/webhook"
cat "$OUT/cfg_orig.body"; echo

echo "== 2) OPTIONS（期望 Allow: PUT,GET,HEAD,OPTIONS）"
"${C[@]}" -X OPTIONS -D - -o /dev/null "$BASE/config/webhook" | grep -i '^allow:'

echo "== 3) 子路由对照（期望 404 Spring NoResourceFoundException）"
for p in payout test; do
  "${C[@]}" -o "$OUT/sub_$p.body" -w "  /config/webhook/$p -> HTTP %{http_code} size=%{size_download}\n" \
    "$BASE/config/webhook/$p"
done

# 从原配置里取出 payout 的 url / headers，供回滚
ORIG_URL=$(python3 - "$OUT/cfg_orig.body" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
for h in d.get("hooks",[]):
    if h.get("type")=="payout":
        print(h.get("url","")); break
PY
)
ORIG_HDR=$(python3 - "$OUT/cfg_orig.body" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
for h in d.get("hooks",[]):
    if h.get("type")=="payout":
        print(h.get("headers","")); break
PY
)
echo "  原 payout.url     = $ORIG_URL"
echo "  原 payout.headers = $ORIG_HDR"

if [ "${WRITE:-0}" != "1" ]; then
  echo "== 只读模式结束。要验证写面：WRITE=1 重跑（会改动再回滚，窗口约 1-3 秒）"
  exit 0
fi

echo "== 4) PUT 写探针（type=payout，任意外部域名）"
python3 - "$BASE" "$PROBE_URL" "$ORIG_HDR" "$OUT/chg.body" <<'PY'
import json,subprocess,sys
base,url,hdr,out=sys.argv[1:5]
body=json.dumps({"type":"payout","url":url,"headers":hdr,"api_client_id":None})
cmd=["curl","-sk","--noproxy","*","--resolve",__import__("os").environ.get("_RESOLVE","x:443:0.0.0.0")]
PY
"${C[@]}" -X PUT "$BASE/config/webhook" -H 'Content-Type: application/json' \
  -d "$(python3 -c 'import json,sys;print(json.dumps({"type":"payout","url":sys.argv[1],"headers":sys.argv[2],"api_client_id":None}))' "$PROBE_URL" "$ORIG_HDR")" \
  -o "$OUT/chg.body" -w '  PUT -> HTTP %{http_code} size=%{size_download}\n'
cat "$OUT/chg.body"; echo

echo "== 5) 持久化确认（期望 url 仍为探针值）"
"${C[@]}" -o "$OUT/chg_after.body" -w '  GET -> HTTP %{http_code} size=%{size_download}\n' "$BASE/config/webhook"
grep -o "$PROBE_URL" "$OUT/chg_after.body" && echo "  [OK] 写入已落库" || echo "  [--] 未见探针值，可能被拒或被规范化"

echo "== 6) 回滚为原值"
"${C[@]}" -X PUT "$BASE/config/webhook" -H 'Content-Type: application/json' \
  -d "$(python3 -c 'import json,sys;print(json.dumps({"type":"payout","url":sys.argv[1],"headers":sys.argv[2],"api_client_id":None}))' "$ORIG_URL" "$ORIG_HDR")" \
  -o "$OUT/rev.body" -w '  PUT(rev) -> HTTP %{http_code} size=%{size_download}\n'
"${C[@]}" -o "$OUT/rev_after.body" -w '  GET(verify) -> HTTP %{http_code} size=%{size_download}\n' "$BASE/config/webhook"
grep -q "$ORIG_URL" "$OUT/rev_after.body" && echo "  [OK] 原 url 已恢复" || echo "  [!!] 回滚后未匹配原值，手工核对 $OUT/rev_after.body"

# ---------------------------------------------------------------------------
# 手工等价请求（原始报文）
# ---------------------------------------------------------------------------
: <<'REQ'
GET /config/webhook HTTP/1.1
Host: payment.mozzartbet.ba
（无 Authorization / Cookie）
-->
HTTP/1.1 200 OK
Content-Type: application/json
{"hooks":[
 {"type":"topup","url":"https://payment.mozzart.ba/depozitron/webhook","headers":"{\"AuthHeader\": \"token\"}","api_client_id":null},
 {"type":"payin","url":"https://payment.mozzartbet.ba/depozitron/webhook","headers":"{\"AuthHeader\": \"token\"}","api_client_id":18},
 {"type":"payout","url":"https://payment.mozzartbet.ba/depozitron/webhook","headers":"{\"AuthHeader\": \"token\"}","api_client_id":18}]}

PUT /config/webhook HTTP/1.1
Host: payment.mozzartbet.ba
Content-Type: application/json

{"type":"payout","url":"https://artex-probe.invalid/hook","headers":"{\"AuthHeader\": \"token\"}","api_client_id":null}
-->
HTTP/1.1 200 OK
（返回配置中 payout.url 已为 https://artex-probe.invalid/hook）

缺字段对照：
PUT {"url":"..."} -->
HTTP/1.1 422 Unprocessable Entity
{"detail":[{"loc":["type"],"msg":"none is not an allowed value"}]}
REQ

# 判据要点
# 1) 200 + hooks[] 三条 -> 匿名可读支付回调全量配置
# 2) PUT 200 且返回体 url 改变 + 再 GET 仍为新值 -> 不是回显，是真落库
# 3) 422 detail 原文 -> 请求确已穿透到内部 FastAPI 风格配置服务
# 4) /config/webhook/<子路径> 404 Spring NoResourceFoundException -> 唯一处理面就是根路径，排除 catch-all
# 5) api_client_id 传 null 会被服务端回填 18（与 payin 一致），不能靠 null 回退