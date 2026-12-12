#!/usr/bin/env bash
# Okta OIDC client redirect_uri 子域通配判定（三发对照）
# 用法: ./okta_redirect_wildcard.sh <TENANT>.okta.com <AUTHZ_ID> <CLIENT_ID> <TEST_DOMAIN>
# 例  : ./okta_redirect_wildcard.sh tenant.okta.com aus1xxxxxxxxxxxx 0oaXXXXXXXXXXXXXXXX test-domain.com
set -u
OKTA="$1"; AUTHZ="$2"; CID="$3"; DOM="$4"
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
BASE="https://$OKTA/oauth2/$AUTHZ/v1/authorize?client_id=$CID&response_type=code&scope=openid&state=abc&redirect_uri="
# 路径必须与 client 配置一致，ALB OIDC 场景固定为 /oauth2/idpresponse
enc() { python3 -c 'import sys,urllib.parse;print(urllib.parse.quote(sys.argv[1],safe=""))' "$1"; }

hit() {  # $1=label $2=raw redirect_uri
  code=$(curl -sS -o /tmp/r.$$ -w '%{http_code} %{size_download}' -A "$UA" "${BASE}$(enc "$2")")
  title=$(grep -o '<title>[^<]*</title>' /tmp/r.$$ | head -1)
  echo "[$1] $code $title  <= $2"
  rm -f /tmp/r.$$
}

echo "== 1) 基线（合法回调，必须 200）=="
hit baseline "https://$DOM/oauth2/idpresponse"
echo "== 2) 攻击发（任意子域，200 即通配成立）=="
hit wildcard "https://foo.$DOM/oauth2/idpresponse"
echo "== 3) 阴性对照（必须全 400，证明不是全放行/后缀匹配）=="
hit ctl-other-domain      "https://evil.example/cb"
hit ctl-suffix-dot        "https://$DOM.evil.example/oauth2/idpresponse"
hit ctl-suffix-prefix     "https://evil$DOM/oauth2/idpresponse"
hit ctl-userinfo          "https://$DOM%40evil.example/oauth2/idpresponse"
hit ctl-path-traversal    "https://$DOM/oauth2/idpresponse/../../x"
hit ctl-http-scheme       "http://$DOM/oauth2/idpresponse"
hit ctl-uppercase         "https://$(echo "$DOM" | tr 'a-z' 'A-Z')/oauth2/idpresponse"
echo
echo "判定: baseline=200 且 wildcard=200 且对照组全 400 -> redirect_uri 为 *.$DOM 子域通配"
echo "注意: 200 只说明 redirect_uri 被接受；拿到 code 还需受害者已登录 + 受控子域。"