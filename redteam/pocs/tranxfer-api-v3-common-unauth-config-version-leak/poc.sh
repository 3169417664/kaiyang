#!/usr/bin/env bash
# Tranxfer /api/v3 未授权配置面探测（只读，4 个 GET，间隔 1s）
# 用法: bash tranxfer_unauth_recon.sh https://<TARGET_HOST>
set -u
T="${1:?usage: $0 https://HOST}"
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
OUT="./tranxfer_recon_$(date +%Y%m%d_%H%M%S)"
mkdir -p "$OUT"

probe () {  # $1=path  $2=label
  local p="$1" f="$OUT/$(echo "$1" | tr '/' '_').txt"
  local code size
  code=$(curl -sk --noproxy '*' --http2 -m 20 -A "$UA" -o "$f" \
              -w '%{http_code} %{size_download}' "$T$p")
  echo "[$2] $p -> $code"
  head -c 400 "$f"; echo; echo "----"
  sleep 1
}

# 1) 版本与厂商确认
probe /api/v3/about about
# 2) 公司实例信息（key / 公司名 / 时区 / publicUrl）
probe /api/v3/common/company company
# 3) 公司级认证配置（SAML_ACTIVE / AUTHENTICATION_MODE / TOKEN_RECOVER_PASSWORD ...）
probe /api/v3/common/company-settings company-settings
# 4) 上传/传输校验 schema（files / fileSize / transferSize / expiration / shieldExpiration）
probe /api/v3/validations validations

# 5) 阴性对照：业务/管理面应 401，否则不是"公共配置"而是全局鉴权失效，需重新定级
probe /api/v3/company/users   neg-company-users
probe /api/v3/system/companies neg-system-companies

echo "raw -> $OUT"
echo "判据: about=200 且含 version; company-settings=200 且含 SAML_ACTIVE/AUTHENTICATION_MODE;"
echo "      validations=200 且含 fieldDetail; 对照 company/users, system/companies 应为 401"