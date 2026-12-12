#!/usr/bin/env bash
# Laravel webroot 误配侦察：项目根被当作 DocumentRoot 时的静态直读面
# 用法: bash laravel_webroot_recon.sh https://<TARGET>
# 前置: 零凭据；本机有代理/TUN 时 --noproxy '*'；串行 >=3s

TARGET="${1:?usage: $0 https://host}"
C="curl -sk --noproxy '*' -A 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36' -m 25"

echo "== [0] 阴性基线（排除 SPA 兜底/伪 200） =="
$C -o /dev/null -w '  control /zz-%{http_code} %{size_download}B\n' "$TARGET/zz-$RANDOM$RANDOM"
$C -o /dev/null -w '  /.env    %{http_code} %{size_download}B\n' "$TARGET/.env"
$C -o /dev/null -w '  /.git/HEAD %{http_code} %{size_download}B\n' "$TARGET/.git/HEAD"

echo "== [1] 项目根静态面 =="
for f in composer.json composer.lock vendor/composer/installed.json artisan \
         storage/logs/laravel.log routes/web.php config/app.php; do
  printf '  %-32s ' "$f"
  $C -o /dev/null -w '%{http_code} %{size_download}B %{content_type}\n' "$TARGET/$f"
done

echo "== [2] composer.json 结构（框架版本/入口/命名空间） =="
$C "$TARGET/composer.json" -o composer.json && head -c 1200 composer.json; echo

echo "== [3] composer.lock 精确依赖 =="
$C "$TARGET/composer.lock" -o composer.lock
python3 - <<'PY'
import json,sys
try: d=json.load(open('composer.lock'))
except Exception as e: print("  lock 不可解析:",e); sys.exit(0)
for p in sorted(d.get('packages',[]),key=lambda x:x['name']):
    print(f"  {p['name']:40s} {p.get('version',''):14s} {p.get('time','')}")
print("  total=%d content-hash=%s" % (len(d.get('packages',[])), d.get('content-hash')))
PY

echo "== [4] artisan 是否以源码文本下发 =="
$C "$TARGET/artisan" -o artisan.txt
head -c 300 artisan.txt; echo
grep -q 'Illuminate\\Foundation\\Application' artisan.txt && echo "  => artisan 源码可读（真实源码泄露）"

echo "== [5] 实时日志：绝对路径 / 控制器 / 调用栈 / SQL =="
$C -D log.hdr "$TARGET/storage/logs/laravel.log" -o app.log
head -1 log.hdr
echo "  size=$(wc -c < app.log)B  ERROR_lines=$(grep -cE '\]\s+(production|local|staging)\.(ERROR|CRITICAL)' app.log)"
echo "  -- Windows 绝对路径 --"; grep -oE '[A-Za-z]:\\[^ "]+\.php:[0-9]+' app.log | sort -u | head -8
echo "  -- *nix 绝对路径 --";     grep -oE '/[A-Za-z0-9_./-]+\.php:[0-9]+' app.log | sort -u | head -8
echo "  -- 框架类名 --";         grep -oE 'Illuminate\\[A-Za-z\\]+' app.log | sort -u | head -12
echo "  -- SQL --";               grep -oiE '(select|insert into|update|delete from)[^;]{0,120}' app.log | head -5

echo "== [6] Ignition 路由存在性（配合 ignition <2.5.2 才可用） =="
$C -o /dev/null -D - "$TARGET/_ignition/execute-solution" | head -12
# 405 + Allow: POST = 路由真实存在；404 + nginx 默认页 = 未启用

cat <<'EOF'

判据汇总
  composer.json  200 + application/json + 含 "require"        => 文档根=项目根（成立）
  composer.lock  200 + JSON 可解析 + packages[]                => 精确依赖指纹成立
  artisan        200 + 秒首行 "#!/usr/bin/env php" + Application => CLI 入口源码泄露
  laravel.log    200 + text/x-log + "[TIME] env.ERROR:" 行      => 实时日志泄露（含绝对路径/栈）
  对照组         200 且同尺寸                                   => 伪 200，结论作废
注意：/.env 403 属正常（面板 dotfile 规则），不代表暴露面不存在；本手法通常拿不到 APP_KEY/DB 口令。
EOF