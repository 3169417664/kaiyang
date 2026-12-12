#!/usr/bin/env bash
# =============================================================================
# 边缘缓存将「未知 /api/* 的 404 JSON」缓存 7 天，且 POST 不使既有 GET 缓存失效
# 现场：2026-11-10 08:39 UTC  https://code.pumpkinai.vip:443
#       --resolve code.pumpkinai.vip:443:152.53.165.53（直连，绕过平台流量代理）
# 组件特征：SHELL-API / New API / one-api 系网关，响应带 x-shellapi-request-id
# 定级：low —— 仅 404 错误页被缓存；401/200 鉴权响应带 no-store；未见用户数据
# =============================================================================
#
# 判读矩阵（三发 GET + 一发 POST，顺序不可乱）
#   M1 GET 随机路径   : Cache-Control 含 max-age=604800 且 404 JSON → 面上有戏
#   M2 隔 >=1.4s 再 GET: body 逐字节相同 + x-shellapi-request-id 与 M1 完全相同
#                       ⇒ 命中边缘缓存回放（源站每请求都会新生成 rid，不会重复）
#   M3 同路径 POST    : 得到【新的】request-id ⇒ 方法进缓存键（POST 未被缓存）
#   M4 POST 后再 GET  : body/md5/rid 回到 M1 值 ⇒ POST 未使既有 GET 缓存失效
#   阴性对照          : 带鉴权的 401（如 /api/user/self）应带 no-store 且 rid 每次都变，
#                       否则说明"整站都被缓存"或 rid 判据不成立，结论需重做
#
# 常见失败原因（按出现频率排序）
#   1) 走了本机/平台代理：body 被改写或缓存层被绕过 → 000/403/伪 200。必须 --noproxy '*'
#   2) 多边缘/多源站轮询：rid 天然每次不同 → 误判"未缓存"。用 --resolve 钉死单一 IP 重测
#   3) 目标无 x-shellapi-request-id：改用 Age 头递增 / Date 头 / body 内时间戳 / x-cache 头
#   4) 正常 CDN 短缓存 404（60~300s）属常态；必须实测到"回放"并记录 max-age 数值，
#      不能只凭一个 Cache-Control 响应头就定论
#   5) 顺序错（先 POST 再 GET）会得出相反结论
#
set -u
HOST="${HOST:-code.pumpkinai.vip}"     # 真实 vhost（SNI/URL 必须是它）
IP="${IP:-152.53.165.53}"              # 源站/边缘 IP：固定单一落点，排除多实例轮询
UA="${UA:-Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36}"
P="${P:-/api/zz$(openssl rand -hex 4)}"

CURL=(curl -sS --noproxy '*' -k --path-as-is -A "$UA" --resolve "$HOST:443:$IP")
call(){ "${CURL[@]}" "$@"; }
st(){ head -1 "$1" | tr -d '\r'; }
cc(){ grep -i '^cache-control:' "$1" | tr -d '\r'; }
rid(){ grep -i '^x-shellapi-request-id:' "$1" | tr -d '\r' | awk '{print $2}'; }
md5f(){ md5sum "$1" | cut -d' ' -f1; }
sz(){ wc -c < "$1"; }

echo "=== M1 首访 GET $P ==="
call -D m1.hdr -o m1.body "https://$HOST$P"
echo "  $(st m1.hdr) | $(sz m1.body)B | md5=$(md5f m1.body) | $(cc m1.hdr) | rid=$(rid m1.hdr)"

sleep 1.5
echo "=== M2 二访 GET $P（间隔 1.5s）==="
call -D m2.hdr -o m2.body "https://$HOST$P"
echo "  $(st m2.hdr) | $(sz m2.body)B | md5=$(md5f m2.body) | rid=$(rid m2.hdr)"

HIT=0
if cmp -s m1.body m2.body && [ -n "$(rid m1.hdr)" ] && [ "$(rid m1.hdr)" = "$(rid m2.hdr)" ]; then
  echo "  [+] CACHED：body 逐字节一致 + request-id 保留首访值 ⇒ 边缘缓存回放"
  HIT=1
else
  echo "  [-] 未命中缓存：body 或 rid 有差异。若 rid 每次都不同，先用 --resolve 钉死单 IP 排除多实例轮询"
fi

echo "=== M3 同路径 POST（空 JSON，只读不写）==="
call -X POST -H 'Content-Type: application/json' --data '' -D m3.hdr -o m3.body "https://$HOST$P"
echo "  $(st m3.hdr) | $(sz m3.body)B | rid=$(rid m3.hdr)"
if [ -n "$(rid m3.hdr)" ] && [ "$(rid m3.hdr)" != "$(rid m1.hdr)" ]; then
  echo "  [+] 方法进缓存键：POST 未复用 GET 缓存（新 rid）"
fi

sleep 1.5
echo "=== M4 POST 后再 GET $P ==="
call -D m4.hdr -o m4.body "https://$HOST$P"
echo "  $(st m4.hdr) | $(sz m4.body)B | md5=$(md5f m4.body) | rid=$(rid m4.hdr)"
if [ "$HIT" = "1" ] && cmp -s m1.body m4.body && [ "$(rid m1.hdr)" = "$(rid m4.hdr)" ]; then
  echo "  [+] POST 未使既有 GET 缓存失效：三访回到首访的同一 request-id"
fi

echo "=== 阴性对照：带鉴权的 401 不应被缓存 ==="
for i in 1 2; do
  call -D "n$i.hdr" -o "n$i.body" "https://$HOST/api/user/self"
  echo "  [neg$i] $(st "n$i.hdr") | $(sz "n$i.body")B | $(cc "n$i.hdr") | rid=$(rid "n$i.hdr")"
  sleep 1.2
done
echo "  期望：Cache-Control 含 no-store / private，且两次 rid 不同（否则 rid 判据不成立）"

# =============================================================================
# 原始回显（2026-11-10 08:39 UTC，串行间隔 >=1.4s，原始 hdr+body 已落盘）
# M1 GET /api/zzpois58578m -> HTTP/1.1 404 Not Found
#   Content-Type: application/json; charset=utf-8
#   Cache-Control: max-age=604800
#   x-shellapi-request-id: 2026111008394157733978996e93ae3VjFEOB2H
#   {"error":{"message":"Invalid URL (GET /api/zzpois58578m)","localized_message":"",
#    "type":"invalid_request_error","param":"","code":""}}        (134B, md5=019168f69f)
# M2 同 URL -> 404 / 134B / md5 相同 / rid 仍为 ...VjFEOB2H（首访 08:39:41 时间戳）
# M3 POST 同 URL（Content-Type: application/json，空体）-> 404 / 135B /
#   rid: 2026111008394497235116896e93ae3ZurFKs90（新值 ⇒ 方法进缓存键）
# M4 再 GET -> 404 / 134B / 原 md5 / rid 回到 ...VjFEOB2H（POST 不清缓存）
# neg GET /api/user/self -> 401 + Cache-Control: no-store，两次 rid 不同
#
# 影响边界（定级依据，勿夸大）
# - 只有 404 错误页被缓存；本轮未观测到 401/200 带鉴权或用户数据的响应被缓存
# - 静态后缀伪装（/api/x.json、/api/x.css 等缓存欺骗矩阵）全阴
# - 现实风险：匿名者可用随机路径批量填充边缘缓存（最长 7 天），占用边缘存储；
#   若日后上线同名路由，客户端可能读到陈旧 404
# - 若后续发现 200 个性化响应被缓存（带 Cookie 回放他人数据）→ 升级为 high/critical
# - 证伪条件：同一 GET 重复请求若出现新的 request-id 或 body 变化，则"缓存回放"判读作废
# =============================================================================