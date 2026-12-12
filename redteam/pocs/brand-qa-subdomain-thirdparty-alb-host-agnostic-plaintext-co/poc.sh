#!/usr/bin/env bash
# 品牌子域被第三方 AWS ALB 承载的判定（只读，不改任何 DNS、不发写请求）
# 变量：SUB=待测子域  APEX=品牌 apex 域  IPA=上一步 dig 出的 A 记录
SUB=qa.bitcasino.io
APEX=bitcasino.io

# 0) 解析线索
dig +short "$SUB" A
dig +short "$SUB" CNAME

# 1) 该子域上跑的是谁的应用？（-k 是必须的，见第 2 步）
curl -sk --noproxy '*' -D - "https://$SUB/" -o /tmp/qa_body.txt
head -c 300 /tmp/qa_body.txt; echo
# 期望：HTTP/2 200, content-type: application/json
#       {"name":"Studytok API","version":"1.0.0","status":"ok"}

# 2) 证书主体是否包含品牌域？
openssl s_client -connect "$SUB:443" -servername "$SUB" </dev/null 2>/dev/null \
  | openssl x509 -noout -subject -issuer -ext subjectAltName
# 期望：subject=CN=studytok.com
#       X509v3 Subject Alternative Name: DNS:studytok.com, DNS:*.studytok.com
#       issuer=Amazon RSA 2048 M01      -> 不含任何品牌域

# 3) ALB 是否 Host 无关（控制权脱手的硬证据）
IPA=$(dig +short "$SUB" A | head -1)     # 例：52.30.190.100
curl -sk --noproxy '*' -H 'Host: zz-random-9f2.example' "https://$IPA/" -o /tmp/qa_h1.txt -w 'randomHost=%{http_code}\n'
curl -sk --noproxy '*' -H "Host: $SUB"            "https://$IPA/" -o /tmp/qa_h2.txt -w 'realHost=%{http_code}\n'
md5sum /tmp/qa_h1.txt /tmp/qa_h2.txt      # 两份应一致

# 4) 80 端口明文是否可用、是否接收域名级 Cookie
curl -sS --noproxy '*' -D - -o /dev/null \
  -H 'Cookie: token=DOMAINTOKEN_TEST' \
  "http://$SUB/"
# 期望：HTTP/1.1 200 OK, Content-Type: application/json, Set-Cookie: AWSALB=...

# 5) 浏览器侧：apex HSTS 是否含 includeSubDomains；宿主 cookie 是否 Domain=apex
curl -sk --noproxy '*' -D - -o /dev/null "https://$APEX/" \
  | grep -iE 'strict-transport-security|set-cookie'
# 期望：strict-transport-security: max-age=31536000   （无 includeSubDomains）
#       set-cookie: ...; Domain=bitcasino.io           （域级 cookie 覆盖该第三方子域）