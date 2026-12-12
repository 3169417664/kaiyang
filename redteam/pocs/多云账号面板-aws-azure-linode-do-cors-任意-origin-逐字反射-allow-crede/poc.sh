#!/usr/bin/env bash
# 多云账号面板 CORS 任意 Origin 反射 + Allow-Credentials:true 判定脚本（只读，零凭据）
# 用法: ./cors_multi_cloud_panel_reflect_any_origin_acac.sh http://20.24.211.216:28080 /api/aws/account
set -u
BASE="${1:-http://20.24.211.216:28080}"
EP="${2:-/api/aws/account}"
ORIGIN="${3:-https://evil.example}"
C=(curl -si --noproxy '*' --max-time 10)

echo "=== [1] OPTIONS 预检（关键：是否在登录中间件前短路 + 是否反射 Origin） ==="
"${C[@]}" -X OPTIONS "$BASE$EP" \
  -H "Origin: $ORIGIN" \
  -H "Access-Control-Request-Method: GET" \
  -H "Access-Control-Request-Headers: x-token" | sed -n '1,20p'

echo
echo "=== [2] 真实业务端点带 Origin（看 ACAO/ACAC + 业务信封） ==="
"${C[@]}" "$BASE$EP" -H "Origin: $ORIGIN" | sed -n '1,25p'

echo
echo "=== [3] 阴性对照：不带 Origin（不应出现任何 Access-Control-Allow-* 头） ==="
"${C[@]}" "$BASE$EP" | sed -n '1,15p'

echo
echo "=== [4] 全站性确认：换一个业务路径（登录接口）带同一 Origin ==="
"${C[@]}" "$BASE/api/users/login" -H "Origin: $ORIGIN" | sed -n '1,15p'

echo
echo "=== [5] 实例指纹对照：随机路径应为 Django 404 ==="
"${C[@]}" "$BASE/zzq_artex_$(date +%s)" | sed -n '1,10p'

cat <<'NOTE'
判据汇总：
  命中 = OPTIONS 200 且 ACAO 逐字回显 <ORIGIN>，同时 ACAC: true、Allow-Methods: *、Allow-Headers 含 X-Token；
         且 GET 业务端点同样回 ACAO/ACAC（未登录 body 通常是 {"code":50008,"message":"登录会话失效，请重新登录"}）。
  反射性 = 去掉 Origin 后 ACAO 消失（若恒为 * 或固定域，属另一类配置问题，不是反射）。
  可利用性 = 受害者浏览器持有该面板的有效会话（Cookie 承载）；攻击页 credentials:'include' 即可跨域读响应体。
  若鉴权仅靠 localStorage 里的 X-Token 头，CORS 反射本身不足以读出数据，需先拿到令牌。

典型响应（实测）：
  HTTP/1.1 200 OK
  Access-Control-Allow-Credentials: true
  Access-Control-Allow-Origin: https://evil.example
  Access-Control-Allow-Methods: *
  Access-Control-Allow-Headers: XMLHttpRequest, X_FILENAME, accept-encoding, authorization, content-type, X-Token, x-token, dnt, origin, user-agent, x-csrftoken, x-requested-with
  Access-Control-Max-Age: 86400
  Content-Length: 0
NOTE