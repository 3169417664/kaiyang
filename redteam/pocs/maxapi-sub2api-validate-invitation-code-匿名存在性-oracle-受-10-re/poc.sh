#!/bin/bash
# MaxAPI/Sub2API 邀请码 oracle 限流探针（只用于确认限流阈值，不要用于枚举）
# 结论：约 10 req/min 即 429；命中即停，勿继续加压
T=http://209.236.112.246:8080/api/v1/auth/validate-invitation-code
probe() {
  curl --noproxy '*' -sS -m 20 -A "$ARTEX_UA" -H 'Content-Type: application/json' \
    -d "{\"code\":\"$1\"}" -w ' HTTP=%{http_code} SIZE=%{size_download} T=%{time_total}\n' "$T"
}
# 1) 契约复核：空体应回 400/146B 含 ValidateInvitationCodeRequest.Code
curl --noproxy '*' -sS -H 'Content-Type: application/json' -d '{}' -w ' HTTP=%{http_code}\n' "$T"
# 2) 单发生命码（非枚举）：观察两态
probe 'MAXAPI'
# 3) 判据：
#    200 + {"code":0,...,"valid":false,"error_code":"INVITATION_CODE_NOT_FOUND"}  -> 码不存在
#    200 + {"code":0,...,"valid":true, ...}                                        -> 命中（停止一切写操作，只记录）
#    429 + {"error":"rate limit exceeded",...}                                     -> 已被限流，立即整体停止