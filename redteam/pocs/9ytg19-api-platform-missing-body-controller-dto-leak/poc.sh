#!/usr/bin/env bash
# 9ytg19.com 同后端 /api/platform 写端点「空体」回显 Spring 完整方法签名
# 目的：一次拿全内部 Controller / DTO 全限定类名与形参泛型，作为后续参数构造字典
# 前置：任意有效普通玩家会话（user_type=2 / iz_agent=false 即可）
# 红线：全程只发「空体」POST，不带任何业务字段 ⇒ 零写操作、零资金动作

TOKEN="<玩家会话token>"
HOST="https://h5.9yyl9.com"      # 主站 9ytg19.com 的 302 落点；其它租户先跟 302
TENANT="1082"
H_SOUCE="game-h5"                # 站方拼写就是 Souce（不是 Source）

hdr=(-H "token: $TOKEN" -H "Tenant: $TENANT" -H "Souce: $H_SOUCE")

# ── 0) 路由 oracle 基线（必做）──────────────────────────────────────────────
# 带 token 的不存在路径 → 200/94B {"code":500,"message":"No static resource <path>.",...}
# 去 token 的不存在路径 → 200/94B {"code":4001,"message":"You are not logged in, please log in first",...}
# 两者都把「不存在」和「真实 handler」区分开：handler 抛的是
#   "Required request body is missing: <完整方法签名>"（230~241B），文案与体积都不同
curl -sk "$HOST/api/platform/zzz-nonexistent-qa40051" "${hdr[@]}"; echo

# ── 1) 7 条写端点：真·空体 POST（Content-Length: 0）────────────────────────
for p in \
  agent/redPacket/send \
  agent/redPacket/receive \
  agent/redPacket/before \
  barrage/send-normal \
  barrage/send-interactive \
  barrage/save-user-coins-select-list \
  live/setAnnmsFlg
do
  printf '\n=== %s ===\n' "$p"
  curl -sk -X POST "$HOST/api/platform/$p" "${hdr[@]}" \
       -H "Content-Type: application/json" --data-binary "" \
       -w '\n[%{http_code} %{size_download}B]\n'
done

# ── 2) 实测回显（2026-11-09，tenant=1082，普通玩家 uid=963090 / user_type=2）──
# POST /api/platform/agent/redPacket/send        → 200 / 234B
#   {"code":500,"message":"Required request body is missing: public net.ubet.common.base.UbetResult<?> net.ubet.platform.controller.agent.RedPacketController.sendPacket(net.ubet.common.core.domain.RedPacketReq)","status":"fail","data":{}}
# POST /api/platform/agent/redPacket/receive     → 200 / 237B
#   … RedPacketController.getPacket(net.ubet.common.core.domain.RedPacketReceive)
# POST /api/platform/agent/redPacket/before      → 200 / 236B
#   … RedPacketController.before(net.ubet.common.core.domain.RedPacketBeforeReq)
# POST /api/platform/barrage/send-normal         → 200 / 231B
#   … net.ubet.platform.controller.live.BarrageController.sendNormal(net.ubet.platform.client.live.dto.SendNormalReq)
# POST /api/platform/barrage/send-interactive    → 200 / 241B
#   … BarrageController.sendInteractive(… SendInteractiveReq)
# POST /api/platform/barrage/save-user-coins-select-list → 200 / 230B
#   … BarrageController.saveUserCoinsSelectList(java.util.List<java.lang.Integer>)
# POST /api/platform/live/setAnnmsFlg            → 200 / 238B
#   … net.ubet.platform.controller.live.LiveController.setAnnmsFg(java.util.Map<java.lang.String, java.lang.Integer>)

# ── 3) 旁证：真实路由 + 方法错也有独立指纹（可与 94B 兜底区分）──────────────
# GET  /api/platform/view/time/snap/saveViewTime   → 88B "Request method 'GET' is not supported"
# POST /api/platform/agent/imSystemSet/followSet   → 89B "Request method 'POST' is not supported"

# ── 4) 影响边界 ─────────────────────────────────────────────────────────────
# 仅泄露内部包结构 / 类名 / 形参类型；无数据、无命令执行、无资金影响；
# 不构成访问控制绕过（仍需有效 token）。定级 low。
# 证伪条件：生产构建关闭 Spring 异常原文回显（统一错误页）→ 本条不成立。