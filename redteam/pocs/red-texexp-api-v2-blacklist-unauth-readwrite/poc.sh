#!/usr/bin/env bash
# red.texexp.com /api/v2 无鉴权读写的可复现验证
# 仅用于授权测试；写入一律使用自造 userId，勿碰真实 anonymousId
set -u
BASE="${BASE:-https://red.texexp.com}"
UID_A="${UID_A:-probe-zz-1}"
UID_CTRL="${UID_CTRL:-probe-zz-control}"
SKIP="${SKIP:-probe-skip-1}"

# 关键：每条 curl 都必须带 --noproxy '*'，否则本地代理会改出口 IP/返回代理页，结论全错
get_bl() { curl -sS -i --noproxy '*' "$BASE/api/v2/blacklist?userId=$1"; }

echo '== 0) 基线：未用过的 userId 应返回空列表 =='
get_bl "$UID_A"

echo '== 1) 阴性对照：另一个未用过的 userId =='
get_bl "$UID_CTRL"

echo '== 2) 无鉴权写入（无 Cookie / 无 Authorization） =='
curl -sS -i --noproxy '*' -X POST "$BASE/api/v2/blacklist" \
  -H 'Content-Type: application/json' \
  -d "{\"userId\":\"$UID_A\",\"skipId\":\"$SKIP\"}"
# 期望：HTTP/2 200  {"message":"added to blacklist"}

echo '== 3) 回读，证明已持久化且读取同样免鉴权 =='
get_bl "$UID_A"
# 期望：HTTP/2 200  {"blacklist":["probe-skip-1"]}

echo '== 4) 对照再读一次，确认数据按 userId 隔离 =='
get_bl "$UID_CTRL"
# 期望：HTTP/2 200  {"blacklist":[]}

echo '== 5) 侧翼：/api/v2/domains 同组接口无鉴权，泄漏国家→落地域名池 =='
curl -sS -i --noproxy '*' "$BASE/api/v2/domains?country=US&userId=1"
# 期望：200 {"name":"<默认落地域>","id":"<uuid>","country":"","tags":null,"weight":0,"cdn_provider":""}

# ---- 结论判定 ----
# 成立：步骤 2 返回 added to blacklist，步骤 3 原样读回，步骤 4 为空。
# 不成立：任何一步 401/403，或 POST 后读回仍为空（可能被 WAF 拦，或字段名不同）。
# 补充：写入会持久化，未见删除接口，测试前记下注入的 (userId, skipId) 以便报告与善后说明。

# ===== 2026-11-10 二次独立验证（task#189，经平台 mitm 代理，curl -sk）=====
# 目标 https://red.texexp.com；全程无 Authorization / Cookie / Session
# 响应头：access-control-allow-origin: *
#
# 1) 读任意 userId：
#    GET /api/v2/blacklist?userId=probeuser1
#    -> HTTP 200 {"blacklist":[]}
# 2) 向同一"用户"写入：
#    POST /api/v2/blacklist
#    Content-Type: application/json
#    {"userId":"probeuser1","skipId":"probe-skip-2"}
#    -> HTTP 200 {"message":"added to blacklist"}
# 3) 回读（证明持久化 + 读面同样免鉴权）：
#    GET /api/v2/blacklist?userId=probeuser1
#    -> HTTP 200 {"blacklist":["probe-skip-2"]}
# 4) 字段模型探测（只读）：
#    POST /api/v2/blacklist  {}  -> HTTP 400
#    {"errors":[{"Field":"UserId","Msg":"This field is required"},
#               {"Field":"SkipId","Msg":"This field is required"}]}
#    服务端回显字段名，确认唯一入参为 userId + skipId。
# 5) userId 来源：官方前端 JS 中取自 RudderStack getAnonymousId()（客户端生成并存 localStorage），
#    验证者可自造或从任意访客侧取得，因此"跨用户"读写成立。
#
# 重要陷阱：skipId 传非合法域 ID 时 POST 仍返回 200 + "added to blacklist"，但 GET 回读为空。
# 因此判据必须是「写后用同一 userId 回读一致」，不能只看 success 文案。