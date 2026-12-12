# PocketBase 远程版本指纹（无需登录/无需 admin UI）
# 版本映射来自官方 release notes：
#   v0.37.0 起 auth-methods 的每个 oauth2 provider 附带内联 SVG logo
#   v0.39.4 起 /api/collections/{c}/auth-with-oauth2（authWithOAuth2Code）移除 redirectURL 必填校验
#   v0.40.0 起默认安全响应头新增 Cross-Origin-Opener-Policy: same-origin
#   v0.23.0 起 auth-methods 才出现 mfa/otp 字段（可作下限锚点）

UA="${ARTEX_UA:-curl/8}"
H="https://<pb-host>"

# 锚点1：logo 内联 → >=0.37.0（同时看 mfa/otp 判断 >=0.23）
curl -sS --noproxy '*' -A "$UA" "$H/api/collections/users/auth-methods" \
 | python3 -c 'import sys,json;d=json.load(sys.stdin);print("mfa",d.get("mfa"),"otp",d.get("otp"));[print(p["name"],len(p.get("logo","")),p.get("logo","")[:20]) for p in d.get("oauth2",{}).get("providers",[])]'

# 锚点2：redirectURL 非必填 → >=0.39.4
curl -sS --noproxy '*' -A "$UA" -X POST -H 'Content-Type: application/json' \
 -d '{"provider":"github","code":"x","codeVerifier":"x"}' \
 "$H/api/collections/users/auth-with-oauth2"
#   >=0.39.4 → {"data":{},"message":"Failed to fetch OAuth2 token.",...}
#   <0.39.4  → data.redirectURL.code == validation_required
# 对照（必做）：空 body 应返回 data.code/data.provider 的 validation_required，证明校验器在工作

# 锚点3：COOP → >=0.40.0
curl -sS --noproxy '*' -A "$UA" -D - -o /dev/null "$H/api/health" | grep -i cross-origin-opener-policy