#!/usr/bin/env bash
# Kong/APISIX 网关零凭据「路由存在性」五态枚举 + 内部组件版本/上游拓扑泄露
# 用法: ./kong_route_probe.sh <host> [edge_ip] [path ...]
#   例: ./kong_route_probe.sh www.example.com 203.0.113.10 /v2/support/home /inner /broker
# 说明:
#   - 全程只读 GET，零 Cookie / 零 Authorization；每次请求串行 sleep $DELAY（默认 3s）
#   - 有本机/平台代理时必须 --noproxy '*'，否则 CONNECT 502 / 响应被改写 = 全量假阴性
#   - 站点常见前置反爬挑战页（如 ~8.2KB 且含 alicfw_gfver / parm_0 / onload="check()"）
#     命中即作废重试，不要把挑战页当成业务响应
set -u
H="${1:?usage: $0 <host> [edge_ip] [path ...]}"
IP="${2:-}"
shift 2 2>/dev/null || shift 1
PATHS=("$@")
[ ${#PATHS[@]} -eq 0 ] && PATHS=(/v2/support/zzz-r4nd0m$(date +%s) / /en-eu/%ff%fe /api/v5/public/time /priapi/actuator /v2/zzz-r4nd0m$(date +%s))

UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
DELAY="${DELAY:-3}"
RES=(); [ -n "$IP" ] && RES=(--resolve "$H:443:$IP")
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT

hr(){ printf '%s\n' "--------------------------------------------------------------------------------"; }

probe() {
  local path="$1" n="$2"
  local hdr="$TMP/$n.hdr" body="$TMP/$n.body"
  local code size ctype boss loc render
  code=$(curl -sS -k --noproxy '*' --http2 --path-as-is -A "$UA" -m 25 \
         -D "$hdr" -o "$body" -w '%{http_code}' "${RES[@]}" "https://$H$path" 2>"$TMP/$n.err") || code="ERR"
  size=$(wc -c < "$body" 2>/dev/null | tr -d ' ')
  ctype=$(grep -i '^content-type:' "$hdr" 2>/dev/null | tr -d '\r' | head -1 | cut -d' ' -f2-)
  boss=$(grep -i '^boss-iam-sdk-version:' "$hdr" 2>/dev/null | tr -d '\r' | awk '{print $2}')
  render=$(grep -i '^x-render-type:' "$hdr" 2>/dev/null | tr -d '\r' | awk '{print $2}')
  loc=$(grep -i '^location:' "$hdr" 2>/dev/null | tr -d '\r' | cut -d' ' -f2-)

  # ---- 响应形态分类（判据按 content-length + content-type + 特征头/体，比状态码可靠）----
  # 顺序很重要：先认 body 特征，再用体积+类型兜底
  local verdict
  if grep -q 'no Route matched with those values' "$body" 2>/dev/null; then
    verdict="NOT_ROUTE(kong catch-all ~101B)"
  elif grep -q 'failure to get a peer from the ring-balancer' "$body" 2>/dev/null; then
    verdict="ROUTE_OK/UPSTREAM_NO_PEER(503 ring-balancer ~111B)"
  elif grep -q '"error_message":"Not Found"' "$body" 2>/dev/null; then
    verdict="REGISTERED(upstream-A spring/bff ~102B)"
  elif echo "$ctype" | grep -qi 'text/html' && [ "$size" -gt 40000 ] 2>/dev/null; then
    verdict="NOT_ROUTE(SSR 模板 ${size}B render=${render:--})"
  elif [ "$code" = "302" ] && [ "$size" -le 100 ] 2>/dev/null; then
    verdict="REGISTERED(redirect 302)"
  elif [ "$size" -le 400 ] 2>/dev/null; then
    verdict="REGISTERED?(tiny $size 上游自有响应)"
  else
    verdict="UNKNOWN"
  fi

  printf '%-42s %-4s %-7s %-34s boss=%-12s render=%-18s %s\n' \
    "$path" "$code" "${size}B" "${ctype:-?}" "${boss:--}" "${render:--}" "$verdict"
  [ -n "$loc" ] && printf '%-42s   location: %s\n' "" "$loc"
  # 小响应打印 body 便于人眼复核（大 HTML 不打）
  if [ "$size" -le 400 ] 2>/dev/null; then sed 's/^/                                       | /' "$body" | head -8; fi
  sleep "$DELAY"
}

echo "target: https://$H  ${IP:+(pinned $IP)}  UA=browser  noproxy  delay=${DELAY}s"
hr
n=0
for p in "${PATHS[@]}"; do n=$((n+1)); probe "$p" "$n"; done
hr
cat <<'EOF'
判读表（同一 host 内必须能稳定复现，否则结论作废）:
  A. 404 + text/html + 61~63KB + x-render-type: ALL_SSR|HEADER_FOOTER_SSR + location: /<locale>/<path>
     -> 未注册，被前端 SSR 兜底（"NOT_ROUTE 形态 A"）
  B. 404 + application/json; charset=utf-8 + ~101B + {"message":"no Route matched with those values","error_id":<32hex>}
     -> Kong 自身兜底，该前缀确实没有 Route（"NOT_ROUTE 形态 B"）
        注意：%ff%fe 等非法字节会让已注册前缀也退化为本形态，故它只能当「Kong 在不在」的探针，
        不能当路由 oracle —— 路由枚举要用正常路径的形态分类。
  C. 20~400B + ("error_message":"Not Found" 五段体 或 boss-iam-sdk-version 头 或 302)
     -> 路由命中，请求已到上游应用（"REGISTERED"）；不同错误体 = 不同上游 = 可枚举内部服务边界
  D. 503 + ~111B + "failure to get a peer from the ring-balancer"
     -> 路由命中但该 upstream 当前无健康 peer：只能说明"这条前缀被 Kong 接管"，
        不能作为端点存在/不存在的证据（服务发现 oracle，勿误判）
加做两步再下结论:
  1) 同前缀换一条已知 handler（如 /v2/support/variants GET->405 + x-response-authorization 头）
     验证 405 vs 404 差异 => 该 upstream 只挂了部分 handler
  2) 把同一批路径换 --resolve 到站群其它域名逐字节比对：若完全同构 => 网关不按 Host 分表，
     一份路由表覆盖整个站群，影响面按域名数放大
EOF