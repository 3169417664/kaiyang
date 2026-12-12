#!/usr/bin/env bash
# Sicoob 开发者门户后端 /portal-developers/v2 未授权数据读取（硬编码 portal client 凭据）
# 用法: CID=... CSE=... ./sicoob_portal_developers_unauth.sh [HOST]
set -u
HOST="${1:-https://api.sicoob.com.br}"
P="$HOST/portal-developers/v2"
CID="${CID:-<从开发者门户前端 bundle 的 RHSSO_CLIENT_ID 提取>}"
CSE="${CSE:-<从开发者门户前端 bundle 的 RHSSO_CLIENT_SECRET 提取>}"
CURL="curl -sk --noproxy * -m 30"

echo "=== 0) 对照：无凭据应 401 ==="
$CURL -i "$P/swaggers" | sed -n '1p;$p'

echo "=== 1) /swaggers（swagger 列表）==="
$CURL -w '\n[%{http_code} %{size_download}]\n' -H "client_id: $CID" -H "client_secret: $CSE" "$P/swaggers"

echo "=== 2) /empresas-parceiras（合作伙伴企业名录：nome/cnpj/x509subjectdn/site）==="
$CURL -w '\n[%{http_code} %{size_download}]\n' -H "client_id: $CID" -H "client_secret: $CSE" \
  "$P/empresas-parceiras" -o empresas-parceiras.json
python3 - <<'PY'
import json
d = json.load(open("empresas-parceiras.json"))
print("count =", len(d))
print(json.dumps(d[0], ensure_ascii=False, indent=2))
PY

echo "=== 3) /apis（正式 API 定义 + sandbox 地址）==="
$CURL -w '\n[%{http_code} %{size_download}]\n' -H "client_id: $CID" -H "client_secret: $CSE" \
  "$P/apis" -o apis.json
python3 - <<'PY'
import json
d = json.load(open("apis.json"))
print("api count =", len(d) if isinstance(d, list) else "n/a")
PY

echo "=== 4) 写面（预期 401 JsonWebTokenError，此条不覆盖）==="
for r in aplicativos usuarios escopos restricoes metadados; do
  printf '%-14s ' "$r"
  $CURL -w '[%{http_code} %{size_download}]\n' -H "client_id: $CID" -H "client_secret: $CSE" -o /dev/null "$P/$r"
done