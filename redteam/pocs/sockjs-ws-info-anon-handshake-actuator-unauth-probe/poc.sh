#!/usr/bin/env bash
# Spring Boot 实时层只读定性探针：SockJS /ws/info 握手匿名暴露 + actuator 默认端点未授权
# 全程 GET/HEAD/OPTIONS，零凭据，不建立 STOMP 会话、不发 SEND。
# 用法: ./sockjs_ws_info_actuator_unauth_probe.sh <HOST> [源站IP]
#   HOST        真实域名，用于 Host/SNI（例 slot-loyalty.example.mk）
#   源站IP      可选；目标有 CDN 前置时强烈建议填，做"直连 vs CDN"双通道对照
set -u

HOST="${1:?usage: $0 <HOST> [ORIGIN_IP]}"
ORIGIN="${2:-}"
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36'
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

if [ -n "$ORIGIN" ]; then
  RC=(--resolve "$HOST:443:$ORIGIN" --noproxy '*')
  echo "[*] 通道 = 源站直连 $ORIGIN"
else
  RC=(--noproxy '*')
  echo "[*] 通道 = 公网 DNS"
fi

probe() {  # $1 = path
  local p="$1" i
  i=$(echo "$p" | tr '/?&=' '____')
  printf '\n=== %s\n' "$p"
  curl -sk -A "$UA" --max-time 20 "${RC[@]}" \
       -D "$TMP/h.$i" -o "$TMP/b.$i" \
       -w 'HTTP %{http_code}  size=%{size_download}  ct=%{content_type}\n' \
       "https://$HOST$p" || echo "curl failed"
  head -c 400 "$TMP/b.$i" 2>/dev/null; echo
  # 关键响应头（CF 指纹 / Spring 指纹）
  grep -iE '^(server|content-type|cf-cache-status|cf-ray|allow|www-authenticate):' "$TMP/h.$i" 2>/dev/null | tr -d '\r'
}

RAND="zzq9f3a2c-artex-$(date +%s)"

# ---------- 0) 负对照：必须先 404，否则后面全是 catch-all 假阳性 ----------
probe "/$RAND/rand"

# ---------- 1) SockJS 握手信息（核心判据）----------
# 真实映射也可能带业务前缀：/<service>/ws/info、/<svc>/ws-broker/info
for p in /ws/info /ws/websocket/info /ws-broker/info; do probe "$p"; done

# ---------- 2) 根路径：405 + allow: POST 说明 ws 根映射存在（辅助指纹）----------
probe "/"

# ---------- 3) actuator 默认端点 ----------
for p in /actuator /actuator/info /actuator/health; do probe "$p"; done

# ---------- 4) actuator 其余端点（排除用，期望与随机路径同形 404）----------
for p in mappings configprops env beans loggers metrics heapdump threaddump health/db; do
  probe "/actuator/$p"
done

# ---------- 5) springdoc / swagger 面（阴性也记，用于限定结论为"仅传输层开放"）----------
for p in /v3/api-docs /v3/api-docs.yaml /v3/api-docs.yml /v3/api-docs.json \
         /v3/api-docs/swagger-config /v2/api-docs /swagger-ui/index.html; do
  probe "$p"
done

cat <<'EOF'

---------------- 判定 ----------------
[成立] /ws/info == 200 + application/json;charset=UTF-8 + body 含
       {"entropy":<int>,"origins":["*:*"],"cookie_needed":true,"websocket":true}
       → SockJS 传输端点匿名开放，且 Origin 通配（任意第三方站点可发起跨域实时连接）
[成立] /actuator/info == 200 + application/vnd.spring-boot.actuator.v3+json（值可为 {}）
[成立] /actuator/health == 503 + {"status":"DOWN"}  ← 503 是"匿名可读"，不是被拦
[不成立] 随机路径返回与 /ws/info 相同的 78B/77B → catch-all，结论作废
[不成立] 非通配 origins（固定域白名单）→ 跨域面不成立，只剩 info 泄露
[不成立] 直连源站 200 但公网 CDN 403/大体积 HTML → 边缘拦截，不能断言应用层缺失
[不成立] /actuator/* 全部与随机路径同形 404 → actuator 面未暴露，别写进去
边界：本脚本不 CONNECT/SUBSCRIBE/SEND。要证明 broker 内匿名可读/可发业务帧，
      另起意图做受控 STOMP CONNECT（只读、不 SEND），并注意：
      - SockJS 客户端→服务端每帧必须是 JSON 数组字符串；
      - heart-beat 需自行维持（每 10s 发一次心跳帧），否则被踢；
      - 扇出判据必须是"另一个独立会话收到"，自己收自己只是 echo。
EOF