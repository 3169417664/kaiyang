#!/bin/bash
# Open Finance Brasil ASPSP 端点目录测绘（只读）
UA='Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.0 Mobile/15E148 Safari/604.1'
BANK='santander.com.br'
for brand in openbanking getnet financiamentos ccvm; do
  host="$brand.api.$BANK"; [ "$brand" = openbanking ] && host="openbanking.api.$BANK"
  echo "== $host"
  curl -s -m 30 -A "$UA" "https://$host/open-banking/admin/v2/metrics" -o "metrics_$brand.json" \
    -w 'HTTP:%{http_code} LEN:%{size_download}\n'
  sleep 4
done
# discovery（权威鉴权模型）
curl -s -m 30 -A "$UA" "https://openbanking.api.$BANK/open-banking/security/v2/santander-pf/.well-known/openid-configuration" -o discovery.json
jq '{token_endpoint_auth_methods_supported,token_endpoint_auth_signing_alg_values_supported,tls_client_certificate_bound_access_tokens,scopes_supported}' discovery.json 2>/dev/null \
  || python3 -c "import json;d=json.load(open('discovery.json'));print({k:d.get(k) for k in ['token_endpoint_auth_methods_supported','token_endpoint_auth_signing_alg_values_supported','tls_client_certificate_bound_access_tokens']})"
# 业务面门禁对照（期望 400 invalid_client / mtls_status missing）
curl -s -m 30 -A "$UA" "https://trust-openbanking.api.$BANK/open-banking/consents/v3/consents" -w '\nHTTP:%{http_code}\n'