#!/bin/bash
# ether.fi Cash cash-api KYC 文档「零内容校验」复现
# 目标：dev.cash-api.aws.ether.fi（staging/dev）；生产同类接口在 production.cash-api.aws.ether.fi
# 只用自建测试账号，不要用真实证件/真实身份信息。

BASE="https://dev.cash-api.aws.ether.fi/api"
U="<USER_ID>"          # GET /api/v2/account/available-accounts 里的 userId
A="<ACCOUNT_ID>"       # 同接口 accounts[0].id
COOKIE="session_${U}=<REDACTED>"   # 登录后拿到的会话 Cookie（值已脱敏）
UA="${ARTEX_UA:-Mozilla/5.0}"

api() { # api METHOD PATH [JSON_BODY]
  local m=$1 p=$2 b=$3
  if [ -n "$b" ]; then
    curl -sS --http1.1 -H "Cookie: $COOKIE" -H "X-Active-User: $U" \
      -H "X-Account-Id: $A" -H "X-Client-Platform: web" -A "$UA" \
      -H 'Content-Type: application/json' -X "$m" -d "$b" -w '\n[HTTP %{http_code}]\n' "$BASE$p"
  else
    curl -sS --http1.1 -H "Cookie: $COOKIE" -H "X-Active-User: $U" \
      -H "X-Account-Id: $A" -H "X-Client-Platform: web" -A "$UA" \
      -X "$m" -w '\n[HTTP %{http_code}]\n' "$BASE$p"
  fi
}

# 0) 造一个「不是证件」的 69 字节 PNG（灰度 1x1，后面 commit 完全不看内容）
python3 - <<'PY'
import base64
png = bytes.fromhex(
 "89504e470d0a1a0a0000000d49484452000000010000000108000000001b6cce7a"
 "0000000a49444154789c6360000000020001626d3d0a0000000049454e44ae4260"
 "82")
open("t.png","wb").write(png); print("bytes =", len(png))
PY

# 1) 确认账号已解锁 programmatic KYC + 看 steps/accepts
api GET '/onboarding/kyc/steps?kycSteps=true&addressStep=true&bankingAddress=true'
# 期望 200，steps 含：identity(native, PASSPORT/ID_CARD/DRIVERS/RESIDENCE_PERMIT)、
# proof_of_residence(native, UTILITY_BILL)、selfie(mode=sdk)、applicant_data、questionnaire
# 若这里或后续返回 400 {"code":"programmatic_kyc_disabled"} → 该号未解锁，先走
#   POST /api/onboarding/select {"services":["card"],"entry":"card"} 与 journey，或换号

# （首次若 steps 不存在，先建一次）
# api POST '/onboarding/kyc/consent' '{}'

# 2) 签住址证明的上传 URL（声明 size=69，实际内容随便）
api POST '/onboarding/kyc/documents/upload-url' \
  '{"stepId":"proof_of_residence","idDocType":"UTILITY_BILL","country":"GB","contentType":"image/png","size":69}'
# 201 关键字段：
#   uploadId = <UPLOAD_ID>
#   url      = https://<bucket>.s3.eu-west-1.amazonaws.com/kyc-intake/<USER_ID>/<UPLOAD_ID>?X-Amz-...
#   headers  = {"Content-Type":"image/png"}
#   expiresAt（X-Amz-Expires=300，5 分钟内必须传完）

UPLOAD_ID='<UPLOAD_ID>'
URL='<PRESIGNED_URL>'

# 3) 把任意字节直传进 KYC intake 桶（Content-Type 必须与签名时一致）
curl -sS -X PUT -H 'Content-Type: image/png' --data-binary @t.png "$URL" -w '[HTTP %{http_code}]\n'
# 期望 200，空体

# 4) commit：服务端在这里判「已收到」，无内容审核
api POST "/onboarding/kyc/documents/${UPLOAD_ID}/commit" '{}'
# 期望 201 {"status":"accepted","warnings":[],"steps":[…"id":"proof_of_residence","state":"submitted"…]}

# 5) 身份证件同法（69B PNG 冒充 PASSPORT）
api POST '/onboarding/kyc/documents/upload-url' \
  '{"stepId":"identity","idDocType":"PASSPORT","country":"GB","contentType":"image/png","size":69}'
# → PUT 同一 t.png → POST /documents/<UPLOAD_ID>/commit '{}'
# 期望 201 accepted，identity=submitted

# 6) 收敛验证
api GET '/onboarding/kyc/steps?kycSteps=true&addressStep=true&bankingAddress=true'
# 期望 identity=submitted、proof_of_residence=submitted、applicant_data=submitted、
#     questionnaire=submitted、selfie=missing(mode=sdk)、phone_verification=missing|submitted

api POST '/onboarding/kyc/submit' '{}'
# 201 {"submitted":false,"missing":[{"id":"selfie","kind":"selfie","mode":"sdk","state":"missing"},…]}
# 硬门就剩 selfie（Sumsub liveness），本接口族无法伪造

api GET '/v2/users/me'
# kycApproved=false、kycStatus=init、creditCards=null、rainReady=false
