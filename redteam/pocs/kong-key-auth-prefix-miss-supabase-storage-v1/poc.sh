#!/usr/bin/env bash
# Kong key-auth 前缀漏挂判定：/storage/v1 免凭据直达 Supabase Storage API
# 用法: bash kong_storage_prefix_probe.sh https://<api-host>
# 铁律: 必须直连（--noproxy '*'）；走 mitm 代理会把 200 改成 401/502/截断 → 全阴性假结论
set -u
H="${1:?usage: $0 https://<api-host>}"
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
c() { curl -sk --noproxy '*' --max-time 15 -A "$UA" "$@"; }

echo '### [A] 阴性对照 /auth/v1/settings —— 期望 401 + No API key found in request'
c -D - "$H/auth/v1/settings" -o body.txt | tr -d '\r' | grep -Ei '^(HTTP/|www-authenticate:|x-kong|server:)'
cat body.txt; echo

echo '### [B] 阴性对照 /rest/v1/ —— 期望 401 同上（排除“整站无鉴权”）'
c -D - "$H/rest/v1/" -o body.txt | tr -d '\r' | grep -Ei '^(HTTP/|www-authenticate:|x-kong|server:)'
head -c 300 body.txt; echo

echo '### [C] 主判据 /storage/v1/version —— 期望 200 + 纯文本版本号（本例 1.81.0）'
c -D - "$H/storage/v1/version" -o body.txt | tr -d '\r' | grep -Ei '^(HTTP/|x-kong|server:|content-type:)'
cat body.txt; echo

echo '### [D] /storage/v1/status —— 期望 200 空体'
c -D - -o /dev/null -w '[HTTP %{http_code} | %{size_download}B]\n' "$H/storage/v1/status"

echo '### [E] /storage/v1/ —— 期望 storage-api 原生 Fastify 404（不是 nginx HTML）'
c -D - "$H/storage/v1/" -o body.txt | tr -d '\r' | grep -Ei '^(HTTP/|server:|x-kong)'
head -c 300 body.txt; echo

echo '### [F] 边界 /storage/v1/bucket —— 期望 400 headers must have required property authorization'
c -D - "$H/storage/v1/bucket" -o body.txt | tr -d '\r' | grep -Ei '^(HTTP/|server:)'
head -c 300 body.txt; echo

echo '### [G] 边界 /storage/v1/health —— 期望 400 Invalid Compact JWS'
# 注: 实测 HTTP 状态 400 而 body 内 statusCode 为 "403"，二者不一致属该版本正常表现，按 body 语义判
c -D - "$H/storage/v1/health" -o body.txt | tr -d '\r' | grep -Ei '^(HTTP/|server:)'
head -c 300 body.txt; echo

# ---- 结论模板 ----
# A/B=401 + C=200(version) + E=Fastify 404 + F/G 仍被 storage-api JWT 拦
#   => Kong key-auth 未覆盖 /storage/v1 前缀；影响 = 组件存在性 + 精确版本（可精确匹配 CVE），
#      不可读桶/对象数据。
# 本次实例关键值（仅作对照，复测以实时响应为准）：
#   Server: nginx/1.28.3 (Ubuntu)
#   /storage/v1/version -> 1.81.0
#   /storage/v1/status  -> 200 空体
#   /storage/v1/        -> 404 {"message":"Route GET:/ not found","error":"Not Found","statusCode":404}
#   /storage/v1/bucket  -> 400 {"statusCode":"400","error":"Error","message":"headers must have required property 'authorization'","code":"InvalidRequest"}
#   /storage/v1/health  -> 400 {"statusCode":"403","code":"AccessDenied","error":"Unauthorized","message":"Invalid Compact JWS"}