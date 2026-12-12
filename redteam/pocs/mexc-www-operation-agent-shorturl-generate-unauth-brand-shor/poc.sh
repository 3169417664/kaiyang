#!/usr/bin/env bash
# MEXC 主站 operation/agent 短链接口 —— 零鉴权 + 签名 fail-open 验证
# 用法: bash mexc_operation_shorturl_unauth.sh [基址，默认 https://www.mexc.co]
set -u
A="${1:-https://www.mexc.co}"          # www.mexc.com 同为同一后端；被 403 时用 .co 镜像
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
GEN="$A/api/operation/agent/short_url/generate"
C=(curl -sS -m 30 -A "$UA" -H 'content-type: application/json')

echo "== [1] 匿名生成（无 Cookie / 无 token / 无签名头）"
R=$("${C[@]}" -X POST "$GEN" \
  -d '{"useType":"MEVENT","domain":"mexc.com","path":"/download","lang":"en-US"}')
echo "$R"
CODE=$(printf '%s' "$R" | python3 -c 'import sys,json;d=json.load(sys.stdin)["data"]["shortUrl"];print(d.rsplit("/",1)[-1])' 2>/dev/null)
[ -z "${CODE:-}" ] && { echo "generate failed, stop"; exit 1; }

echo "== [2] 解析短链，确认 301 的 Location 可控（不跟随）"
curl -sS -m 30 -A "$UA" -D - -o /dev/null "https://s.mexc.com/mevent/$CODE" | grep -Ei '^(HTTP|location)'

echo "== [3] domain 塞路径 + query（主机名仍为 mexc.com，剩余串被原样拼接）"
R2=$("${C[@]}" -X POST "$GEN" \
  -d '{"useType":"MEVENT","domain":"mexc.com/security-verify?from=mail","path":"/download","lang":"en-US"}')
echo "$R2"
D2=$(printf '%s' "$R2" | python3 -c 'import sys,json;print(json.load(sys.stdin)["data"]["shortUrl"].rsplit("/",1)[-1])' 2>/dev/null)
# 期望 301 Location: https://mexc.com/security-verify?from=mail/en-US/download
curl -sS -m 30 -A "$UA" -D - -o /dev/null "https://s.mexc.com/mevent/$D2" | grep -Ei '^(HTTP|location)'

echo "== [4] 端口可控"
"${C[@]}" -X POST "$GEN" -d '{"useType":"MEVENT","domain":"mexc.com:8080","path":"/download","lang":"en-US"}'; echo
# 解析后 GET => 301 Location: https://mexc.com:8080/en-US/download

echo "== [5] 签名 fail-open：随机伪造 x-mxc-sign 依然 200 code=0"
"${C[@]}" -X POST "$GEN" \
  -H 'x-mxc-sign: deadbeefdeadbeefdeadbeefdeadbeef' -H 'x-mxc-nonce: 1' \
  -d '{"useType":"MEVENT","domain":"sigtest.mexc.com","path":"/download","lang":"en-US"}'; echo

echo "== [6] 无速率限制：20 个不同子域连发"
ok=0
for i in $(seq 1 20); do
  o=$("${C[@]}" -X POST "$GEN" -d "{\"useType\":\"MEVENT\",\"domain\":\"p$i.mexc.com\",\"path\":\"/download\",\"lang\":\"en-US\"}")
  case "$o" in *'"code":0'*) ok=$((ok+1));; *) echo "FAIL[$i]: $o";; esac
done
echo "success=$ok/20"

echo "== [7] 阴性对照：未知短码应为 302 回站（不是 301）"
curl -sS -m 30 -A "$UA" -D - -o /dev/null "https://s.mexc.com/mevent/AAAAAAAA" | grep -Ei '^(HTTP|location)'

echo "== [8] 边界：主机逃逸全部应被拒（期望 code=99999，不生成短链）"
for d in 'mexc.com.evil.org' 'evilmexc.com' 'mexc.com@evil.org' 'mexc.com\@evil.org' 'mexc.com%2eevil.org'; do
  printf '%-24s => ' "$d"
  "${C[@]}" -X POST "$GEN" -d "{\"useType\":\"MEVENT\",\"domain\":\"$d\",\"path\":\"/download\",\"lang\":\"en-US\"}"; echo
done