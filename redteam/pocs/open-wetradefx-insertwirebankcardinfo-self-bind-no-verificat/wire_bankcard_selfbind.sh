#!/usr/bin/env bash
# open.wetradefx-cn.com 电汇收款卡免验证自助绑定（业务前置校验缺失）
# 用途：验证「KYC 未通过的普通客户能否自行把任意 wire 收款卡绑到提现出款账户上」
# 约束：必须直连（--noproxy '*'）+ 桌面 Chrome UA；token 寿命约 25–70s，先登录后立刻执行。

TARGET="https://open.wetradefx-cn.com"
TOKEN="<REDACTED>"          # Authorization: Bearer <token>
DEVICEID="<REDACTED>"       # deviceid 头
# device_secret 不落盘，运行时从登录响应 / portal2 localStorage 取。
# 每个请求都要重新算 x-timestamp(ms) / x-nonce / x-signature：
#   x-signature = HMAC-SHA256(device_secret, <前端还原的 METHOD+path+ts+nonce 拼接>)
# 拼接规则见同库条目 open-wetradefx-pay-front-withdrawal-audit-missing-role-check，不要猜。

common=(-sS -k --noproxy '*' \
  -A 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36' \
  -H "Authorization: Bearer ${TOKEN}" \
  -H "deviceid: ${DEVICEID}" \
  -H 'Content-Type: application/json' \
  -H 'language: en')

# ① 可达性探针：空体。期望 HTTP 200 + {"code":41002,"success":false,"message":"Submit data exception"}
#    出现 401/403 = token/签名问题；出现 text/plain FORBIDDEN = UA 或代理问题。
curl "${common[@]}" -X POST \
  "${TARGET}/pay/front/userBankCardInfo/insertWireBankCardInfo" \
  --data '{}'

# ② 绑定：字面 DTO，无 verificationCode / purpose / 发码调用。
#    实测最小成功请求体就是下面这些字段（多一个少一个都可能回 41002）。
#    卡号用公开测试卡号，避免使用真实他人卡。
curl "${common[@]}" -X POST \
  "${TARGET}/pay/front/userBankCardInfo/insertWireBankCardInfo" \
  --data '{
    "cardNo": "4111111111111111",
    "isDefaultCard": true,
    "openBankAddress": "1 Test Bank Street, Bangkok",
    "openBankCountry": "THA",
    "openBankCountryName": "Thailand",
    "openBankName": "Test Bank Public Company Limited",
    "recipientAddress": "1 Test Bank Street, Bangkok",
    "recipientCountry": "THA",
    "recipientCountryName": "Thailand",
    "swiftCode": "TESTTHBK"
  }'
# 期望：HTTP 200 {"code":0,"data":<新卡 id>,"success":true}
# data 是服务端生成的卡主键，非 0 即已落库。

# ③ 回读闭环：确认归属本会话（userId 必须等于自己登录账号的 uid）。
# 期望 data[] 中出现 {"id":<上一步 data>,"userId":<本会话 uid>,"cardNo":"4111111111111111",
#   "openBankName":"Test Bank Public Company Limited","swiftCode":"TESTTHBK","isDefaultCard":true,"deleted":false}
curl "${common[@]}" \
  "${TARGET}/pay/front/userBankCardInfo/getWireBankCardInfoList"

# ───────── 判据 ─────────
# 成立：① 空体探针 41002（端点对普通客户可达，非 401/403）
#       ② 绑定回 code=0 + data=<正整数>
#       ③ 回读列表含该卡且 userId == 本会话 uid、isDefaultCard=true
#       ④ 全程没有 verificationCode/purpose 字段，也没有任何发码请求
# 影响：提现出款收款方由客户自控 —— 可绑任意卡并设为默认，后续提现按此卡出款；
#       KYC 未通过、无短信/邮箱验证、无人工审核。下一步应验证「绑卡后能否真实提交提现单」。

# ───────── 失败排查 ─────────
# 401 / HTTP 403 JSON            → token 过期（寿命短）或 device HMAC 签名错，重新登录并重算每个请求
# 403 text/plain "FORBIDDEN"     → HeadlessChrome UA 或走了代理/代理池；换桌面 UA 并 --noproxy '*'
# code=41002 Submit data exception → 空体或字段名/类型不符，DTO 校验未过（接口本身可达）
# code 其它非 0                  → 看 message：卡号格式、国家二字码、SWIFT 格式等业务校验
# 回读列表为空                   → 绑定其实没成功，别把 code=0 当落库证据，必须回读
