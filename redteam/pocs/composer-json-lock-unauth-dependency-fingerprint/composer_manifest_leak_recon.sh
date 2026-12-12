#!/usr/bin/env bash
# composer.json / composer.lock 未鉴权暴露 -> 依赖版本精确指纹
# 用法: bash composer_manifest_leak_recon.sh https://iappapi.example.com
# 前置: 无需任何凭据; 本机有代理/TUN 时保持 --noproxy '*'

TARGET="${1:?usage: $0 https://host}"
CURL="curl -sk --noproxy * -A Mozilla/5.0 -m 20"

echo "== [0] 对照组（排除 SPA 伪 200 / WAF 统一页） =="
for p in "/zz-not-exist-$(date +%s)" "/.env" "/.git/config"; do
  $CURL -o /dev/null -w "  $p -> %{http_code} %{size_download}\n" "$TARGET$p"
done

echo "== [1] 清单探测 =="
for f in composer.json composer.lock; do
  $CURL -o /dev/null -w "  /$f -> %{http_code} %{size_download}\n" "$TARGET/$f"
done

echo "== [2] composer.json 结构 =="
$CURL "$TARGET/composer.json" -o composer.json
head -c 2000 composer.json; echo

echo "== [3] composer.lock 精确版本 =="
$CURL "$TARGET/composer.lock" -o composer.lock
python3 - <<'PY'
import json,sys
try:
    d=json.load(open('composer.lock'))
except Exception as e:
    print("  lock 不可解析:",e); sys.exit(0)
pk=d.get('packages',[])
for p in sorted(pk,key=lambda x:x['name']):
    print(f"  {p['name']:38s} {p.get('version',''):14s} {p.get('time','')}")
print(f"  total={len(pk)} content-hash={d.get('content-hash')}")
PY

echo "== [4] 入口/源码路径是否被直接路由 =="
for p in "/includes/RequestHeaders.php" "/vendor/autoload.php" "/index.php"; do
  $CURL -o /dev/null -w "  $p -> %{http_code} %{size_download} %{content_type}\n" "$TARGET$p"
done

# 判据:
#   composer.json  200 且 body 含 "autoload"/"require"      => 泄露成立
#   composer.lock  200 且 body 含 "content-hash"/"packages"  => 版本指纹成立(最强)
#   对照组 200 同尺寸                                          => 伪 200, 结论作废
#   .env 403 但 composer 200                                   => 仅说明 WAF 未覆盖该路径, 不影响结论