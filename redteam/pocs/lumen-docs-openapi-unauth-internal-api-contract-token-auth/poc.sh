#!/usr/bin/env bash
# Lumen/框架 /docs 匿名导出 OpenAPI 契约 + 鉴权形态判读
# 用法: ./lumen-docs-openapi-anon-dump.sh https://ms-wks.life.tecalis.com [origin_ip]
# 注意: 本机挂代理必须 --noproxy '*'；多 vhost 同 IP 时传 origin_ip 用 --resolve 钉住。
set -u
T="${1:?usage: $0 https://<HOST> [origin_ip]}"; T="${T%/}"
HOST="$(printf '%s' "$T" | sed -E 's#^https?://##; s#/.*##')"
IP="${2:-}"
RES=""
[ -n "$IP" ] && RES="--resolve ${HOST}:443:${IP}"
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36'

echo "== [0] 网络前置：确认 443 直连（不经代理） =="
curl -sk --noproxy '*' $RES -o /dev/null -w 'connect=%{http_code} ip=%{remote_ip}\n' "$T/" -A "$UA"

echo
echo "== [1] 一发定性：/docs 匿名可读 =="
curl -sk --noproxy '*' $RES -A "$UA" -D docs.hdr -o docs.json "$T/docs"
head -1 docs.hdr
grep -i -E '^(content-type|content-length|server|access-control)[^:]*:' docs.hdr || true
echo "size: $(wc -c < docs.json) bytes"
head -c 300 docs.json; echo

echo
echo "== [2] 契约解析：端点清单 + 鉴权形态 =="
python3 - <<'PY' 2>/dev/null || { echo "!! docs.json 不是合法 JSON（可能是回落页/代理页）"; exit 1; }
import json
d=json.load(open('docs.json')); i=d.get('info',{}) or {}
print('openapi :', d.get('openapi'))
print('title   :', i.get('title'), '| version:', i.get('version'))
print('servers :', d.get('servers'))
paths=d.get('paths',{}) or {}
print('paths   :', len(paths))
print('securitySchemes:', (d.get('components') or {}).get('securitySchemes'))
for p,ops in paths.items():
    for m,op in (ops or {}).items():
        if not isinstance(op,dict): continue
        ps=[x.get('name') for x in (op.get('parameters') or []) if isinstance(x,dict)]
        print(f'{m.upper():6} {p:50} params={ps} security={op.get("security")}')
PY

echo
echo "== [3] 常见文档路径兜底 =="
for p in /docs /docs/ /api/docs /openapi.json /swagger.json /swagger/v1/swagger.json /v1/docs /docs.json; do
  curl -sk --noproxy '*' $RES -o /dev/null -w "$p %{http_code} %{size_download}\n" "$T$p"
done

echo
echo "== [4] 同主机 Lumen APP_DEBUG 调试页（同族见 kb 1703） =="
curl -sk --noproxy '*' $RES -A "$UA" -o r404.html -w 'code=%{http_code} size=%{size_download} ct=%{content_type}\n' "$T/ZZNoSuchRoute_99127"
grep -oE '/var/www/[^"<> ]+\.php(:[0-9]+)?' r404.html | sort -u | head -20
grep -oE 'RoutesRequests\.php:? ?(line )?[0-9]+|NotFoundHttpException' r404.html | sort -u | head

# 判据汇总：
#  · /docs 返回 200 + application/json + 数万字节 + 可 json.load 且含 openapi/paths => 契约匿名泄露成立
#  · securitySchemes 为空 且 端点为 /xxx/{token} 形态 => 鉴权靠 URL token，是 PII 枚举评估面
#  · 404 未知路由返回十万字节 HTML + /var/www/... 绝对路径 => 同主机 APP_DEBUG=true（见 kb 1703）
# 实录（2026-11-14 task#7）：
#  · /docs -> 200 / application/json / 83022B / openapi 3.0.0 / 53 paths / securitySchemes 空
#  · /login?document=&app_code=、/employer/、/employer/avatar_data、/getEmployer/{token}、
#    /getBrowserHistory/{token}、/setScreenshots、/setControlParameters、/setTimeJira
#  · /ZZNoSuchRoute_99127 -> 404 / 107924B，含 /var/www/life_wks_api/releases/47/public/index.php:28