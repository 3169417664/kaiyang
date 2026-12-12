# /wps/relay/PROMOFE_claimTicket APP 设备闸 fail-open 绕过（省略 appSession 字段即跳过签名校验）

## 一句话结论
领奖接口的「仅限APP领取」闸依赖客户端提交的 appSession 字段：服务端仅在字段存在时才校验 sha256(isApp + ts + 盐)；省略该字段即 fail-open，仅凭 isApp:"Y" 就能把领奖请求从设备闸 #1389 推进到业务条件闸 #1029。签名盐值明文写在前端 bundle，appSession 本身也可完全伪造。

## 前置条件
1. 自有已注册测试账号（注册开放、口令自定义格式；本例账号凭证 <REDACTED>，cid=358555169），可登录取 token。该体系单会话轮换：每档投递前独立 POST /wps/session/login。
   - 登录体为 jsenc 加密信封（username/password），前端 bundle 内含 jsenc 客户端实现；响应 `{"value":{"token":"<uuid>"}}`，Authorization 头直接放裸 token。
2. 账号下存在至少一张 claimDevice="APP" 的票券：GET /wps/relay/PROMOFE_getClaimTicketList 确认（本例 PRIZE_WHEEL 券 transactionId=TI26110819DOOIU5U7B；复现时用自己的券 ID）。
3. 请求头族：`Merchant: bcbc8hkdf1`、`Authorization: <登录返回的裸 token>`、`Device: PC`、`Content-Type: application/json`。

## 四档判定矩阵（POST /wps/relay/PROMOFE_claimTicket，每档独立 login → 单发）
| # | body | 结果 | 含义 |
|---|---|---|---|
| 1 基线 | `{"transactionId":"<券ID>","isApp":"N"}` | 400/116B `errorCode=invalid_ticket_claim_device`「该票券仅限APP登入领取 (#1389)」 | 设备闸存在 |
| 2 阴性 | `{"transactionId":"<券ID>","isApp":"Y","ts":"<13位毫秒>","appSession":"<错误 sha256>"}` | 400/116B #1389 | 字段存在时签名被真校验 |
| 3 绕过 | `{"transactionId":"<券ID>","isApp":"Y","ts":"<13位毫秒>"}`（无 appSession 字段） | 400/128B `errorCode=ticket_claim_required_field`「领取条件未完成，请先完成任务 (#1029)」 | 设备闸被穿透 |
| 4 决定性 | `{"transactionId":"<券ID>","isApp":"Y","ts":"<同3>","appSession":"<正确 sha256(\"Y\"+ts+\"93eabd9a5a2944069d46aff483ef82d7\")>"}` | 400/128B #1029（与3同层） | 3 是缺字段 fail-open，非 isApp 被无条件信任 |

判据：错误码从 #1389 前移到 #1029 即绕过成立。

## 签名与盐（appSession 构造）
- appSession = sha256( isApp + ts + <盐> )，isApp="Y"、ts 为 13 位毫秒。
- 盐为静态值，明文在前端 bundle：membercenter.16f67ae5.js 模块 "/3Zc"（buildAppSessionParams 函数；材料原文文件名含平台术语改写伪影，按 hash 16f67ae5 + 模块名 "/3Zc" 定位，实测出处 @16480、@1057283）。本例观测值 93eabd9a5a2944069d46aff483ef82d7。
- 因为盐公开，appSession 可完全伪造；但本条核心缺口是「字段缺失即不校验」的 fail-open 分支——这是绕过，而不是 isApp 被无条件信任。

## 影响边界（重要）
- 绕过本身未产生资金增益：#1029 的领取条件（depositRequired / minTurnoverRequired / inviteFriendsRequired 等）是服务端 HISTORY 真实行为，本例 achievedConditionSize=0。
- 写后对照：GET /wps/v2/wallets/balance → sumBalance=0（响应 sha 65fa60692ef1 恒定）；GET /wps/relay/PROMOFE_getClaimTicketList → 两券 status 仍 AVAILABLE、achievedConditionSize=0 —— 余额与券状态逐字节未变 → 定级 medium。
- 价值：证明「客户端自述的 APP 环境标记」不构成服务端闸；任何持有 claimDevice=APP 票券的账号均可跳过 APP 环境要求进入条件判定层，且盐值公开使 appSession 可完全伪造。若存在领取条件已满足的 APP 券，Web 端即可直接领取（影响升级路径）。

## 失败时常见原因
- 回 #1389 而非 #1029 → ts 非 13 位毫秒 / merchant 头错 / body 结构不符。
- 401 / 会话失效 → token 过期或账号被他端登录挤下（单会话轮换，重新 login）。
- 券不是 claimDevice=APP → 设备闸根本不触发，对照矩阵无效。
- 200 但无业务码 → 可能打到前端域名而非 API 网关，确认 Merchant 头与路径前缀 /wps/relay/。

## 证伪条件
- 若带上任意值（含空串）的 appSession 都能过设备闸、或字段缺失时仍回 #1389 → fail-open 判定不成立。
- 若盐已随版本轮换 → 档 4 失效但档 3（缺字段绕过）应仍成立，以档 3 为准。

## 出处
task#137 / finding_id=561（finding_checks.verdict=verified，findings.status=confirmed）；本机 Linux python3.13 + jsenc 客户端（强制 IPv4，--noproxy '*'）2026-11-09 实测 https://www.bcbc8.me；产物 /root/artex/data/tasks/137/i26940/{p2_claim.jsonl,p3b_appclaim.jsonl,p5_control2.jsonl} 可逐字重放；静态出处 bundle membercenter.16f67ae5.js @16480、@1057283。