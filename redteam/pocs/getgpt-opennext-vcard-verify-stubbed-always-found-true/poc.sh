#!/usr/bin/env bash
# getgpt.pro /api/channel/vcard/verify 兑换凭证校验桩化判定 + 姊妹接口口径对照
# 依赖：curl 8.x、python3；必须 --noproxy '*' 直连并带浏览器 UA；串行 ≥2s
set -u
H="${H:-https://getgpt.pro}"
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
J='Content-Type: application/json'
CARD="PROBE-$(cat /proc/sys/kernel/random/uuid)"

echo "=== 0) 构建指纹（证明打到真活构建，不是前置兜底桩）"
curl -sS -k --noproxy '*' -m 20 -A "$UA" "$H/api/health"  -w '\n[http=%{http_code}]\n'
curl -sS -k --noproxy '*' -m 20 -A "$UA" "$H/api/version" -w '\n[http=%{http_code}]\n'
# 实测：/api/health release_version=prod-20261110-222037；/api/version {"version":"af05952"}；响应头 x-opennext:1

echo "=== 1) 参数门：排除『完全空实现返回固定体』"
curl -sS -k --noproxy '*' -m 20 -A "$UA" -H "$J" -X POST "$H/api/channel/vcard/verify" -d '{}' \
  -w '\n[http=%{http_code} size=%{size_download}]\n'
# 期望 400 / 72B：{"success":false,"error":"缺少卡密 cardInfos 字段或格式错误"}
# 若这里也 200 + found:true → 连参数解析都没有，结论要改写

echo "=== 2) 主判据：不可能合法的随机串被判『未使用』"
curl -sS -k --noproxy '*' -m 20 -A "$UA" -H "$J" -X POST "$H/api/channel/vcard/verify" \
  -d "{\"cardInfos\":[\"$CARD\"]}" -w '\n[http=%{http_code} size=%{size_download}]\n'
# 期望 200 / 373B：data[0]={id:null, status:0, statusText:"未使用", productId:3,
#   productName:"Claude"|"ChatGPT", userInfo:null, expiryDate:null,
#   createdAt:"2026-08-04 10:46:40", found:true, boundGptCardInfo:null}

echo "=== 3) 反查库：同输入重复 + 换输入对照"
for i in 1 2 3; do
  curl -sS -k --noproxy '*' -m 20 -A "$UA" -H "$J" -X POST "$H/api/channel/vcard/verify" \
    -d "{\"cardInfos\":[\"$CARD\"]}" \
  | python3 -c 'import sys,json;d=json.load(sys.stdin)["data"][0];print(" ",d["productName"],d["productId"],d["createdAt"],d["found"],d["statusText"],"id=",d["id"])'
  sleep 2
done
for n in 1 2 3 4; do
  X="PROBE-$RANDOM-$n"
  curl -sS -k --noproxy '*' -m 20 -A "$UA" -H "$J" -X POST "$H/api/channel/vcard/verify" \
    -d "{\"cardInfos\":[\"$X\"]}" \
  | python3 -c 'import sys,json;d=json.load(sys.stdin)["data"][0];print(" ",d["cardInfo"],d["productName"],d["createdAt"],d["found"])'
  sleep 1.5
done
# 判据：同串 createdAt 恒定，但 productName 在首→次发之间由 Claude 翻为 ChatGPT（本构建实测 3/3 张新卡复现，
#       之后保持 ChatGPT）；不同串 createdAt 各异（2025-11 ~ 2026-08）、found 恒 true
#       → 字段值 = f(cardInfo)，是『伪造成真』而不是『查询命中』
# 注意：只看到 found:true 不能下结论（真命中同样 true），必须靠本步的派生性把它与真实查询区分开

echo "=== 4) 同构建姊妹接口口径对照（同串两接口结论互斥）"
curl -sS -k --noproxy '*' -m 20 -A "$UA" -H "$J" -X POST "$H/api/business/tm-card-status" \
  -d "{\"code\":\"$CARD\"}" -w '\n[http=%{http_code} size=%{size_download}]\n'
# 期望 200 / 1144B：{"success":true,"data":[{"code":"<同一串>","status":"not_found","is_distributed":false,
#   "bound_email":null,"used_at":null,"type":"recharge", ...}]}
# 即：tm-card-status 判 not_found，vcard/verify 判 found:true「未使用」→ 两接口口径直接冲突，
#      vcard/verify 的判定未落库得到独立印证
# 参数键陷阱：tm-card-status 只认 {"code": "..."}；传 cardInfos/cardInfo/cards/cdkey 均 400「卡密不能为空」
#   （用 cardInfos 打 tm-card-status 会得到 400，是最常见的假阴性误判来源）

echo "=== 5) 前端影响链（确认 found 是唯一判据，决定 UI 显示）"
# 从 /recharge-cp 页取构建期 chunk（chunk 名随构建变化，勿抄死值）：
#   curl -sS --noproxy '*' "$H/recharge-cp" | grep -oE 'static/chunks/app/[^"]+\.js'
# 在 app/recharge-cp/page-*.js 或 702-*.js 中 grep 'vcard' / 'verifyCard'
# 契约：verifyCard → POST /api/channel/vcard/verify {cardInfos:[cdkey]}
#       前端取 data[0].found 为唯一判据 → 命中即展示「兑换凭证验证成功，可以兑换」
# 结论：任何随机/伪造串都会被 UI 展示为『可用』（完整性缺陷）；本接口不回吐任何绑定信息，
#       不构成他人账户信息读取面；能否进一步兑换取决于下游 submit（本轮未写入、未验证）

# ------------------------------------------------------------------
# 常见失败原因（踩过）
# 1) 用 curl 默认 UA → 命中前置分层另一种「伪成功」桩（200/16B {"success":true}），判据全错
# 2) 走本机/平台记录代理 → 响应被改写或 000，假阴性；必须 --noproxy '*'
# 3) 只打 {} 见 400 就判「接口正常」：参数门存在 ≠ 判定逻辑存在
# 4) 只看到 found:true 就下结论：必须做第 3 步的确定性/派生性对照
# 5) 用 cardInfos 打 /api/business/tm-card-status → 恒 400「卡密不能为空」，误判为「接口已下线」
# 6) 用 /api/order/{create-v3,query,prices} 的 404 推断整站业务面下线——该 OpenNext 构建的路由表与同族 Flask 源站不同
# ------------------------------------------------------------------

# 同批相邻观察（同一构建，未被本条判定覆盖，需另行验证）：
#   POST /api/order/claim-coupon 同样零鉴权（无 Cookie/Token/签名/X-Visitor-Id），仅凭格式合法的 11 位手机号
#   即可反复领券：连续 8 次（含 5 个互不相同的手机号）全部 200 且每次返回新的 5 元券码，无频控/无去重/无一号一领；
#   参数门真实（空 phone →「手机号不能为空」；abc →「手机号格式不正确」），但券码打 /api/order/check-coupon
#   回「券码不存在」，是否可兑现未验证，故不并入本条结论。