#!/usr/bin/env bash
# Lumen APP_DEBUG=true 探测：任意未知路由回显 Symfony 调试堆栈（绝对路径 + 中间件链）
# 用法: ./lumen-app-debug-404-stacktrace.sh https://<LUMEN_HOST>
# 注意: 本机挂代理时必须 --noproxy '*'，否则代理页会造出假 404/假 200。
set -u
T="${1:?usage: $0 https://<LUMEN_HOST>}"
T="${T%/}"

echo "== [1] HTML 分支：未知路由 =="
curl -sk --noproxy '*' -D r404.hdr -o r404.html "$T/ZZNoSuchRoute99127"
head -1 r404.hdr
grep -i -E '^(content-type|content-length|server):' r404.hdr
echo "size: $(wc -c < r404.html) bytes"
echo "-- 绝对路径 --"
grep -oE '/[A-Za-z0-9_./-]+\.php' r404.html | sort -u | head -40
echo "-- 框架异常标识 --"
grep -oE 'NotFoundHttpException|RoutesRequests\.php line [0-9]+' r404.html | sort -u

echo
echo "== [2] JSON 分支：Accept: application/json =="
curl -sk --noproxy '*' -H 'Accept: application/json' -D r404j.hdr -o r404.json "$T/api/status"
head -1 r404j.hdr
grep -i '^content-type:' r404j.hdr
echo "size: $(wc -c < r404.json) bytes"
head -c 600 r404.json; echo
python3 - "$T" <<'PY' 2>/dev/null | head -30
import json,sys
d=json.load(open('r404.json'))
print('exception:', d.get('exception'))
print('file     :', d.get('file'))
print('line     :', d.get('line'))
print('trace len:', len(d.get('trace',[])))
PY

echo
echo "== [3] 方法判据：POST / 应 405 + Allow: GET（证明路由表真实） =="
curl -sk --noproxy '*' -X POST -D - -o /dev/null "$T/" -H 'Content-Type: application/json' -d '{}' \
  | grep -i -E '^HTTP/|^allow:'

echo
echo "== [4] 批量一致性：20 个未知路径的状态码/体积应完全相同 =="
for p in $(seq 1 20); do
  curl -sk --noproxy '*' -o /dev/null -w '%{http_code} %{size_download}\n' "$T/zz$p"
done | sort | uniq -c

# 判据汇总：
#  1) 404 + text/html + 体积数万字节 + 正文含 NotFoundHttpException / RoutesRequests.php line 229
#  2) 404 + JSON + file=/var/www/.../vendor/laravel/lumen-framework/src/Concerns/RoutesRequests.php
#  3) POST / → 405 Allow: GET（排除统一兜底 404）
#  4) 20 次未知路径体积/状态完全一致（可 md5 比对正文）
# 上述任一成立即生产环境 APP_DEBUG=true；把 grep 出的 /var/www/<app>/current/app/Http/Middleware/*.php
# 与 public/index.php 连同 trace 帧数一起记录，作为应用结构地图。

# 附带价值：从路径可判断发布结构（current/releases/shared），从中间件名可猜鉴权与参数约定。