#!/usr/bin/env bash
# Web 根目录误部署 Node/Angular 构建工程 -> 依赖清单 / 源码入口 / 构建机路径 情报
# 用法: bash node_build_manifest_expose.sh https://target.example
# 铁律: 必须 --noproxy '*' 直连；判据 = 200 + content-type 吻合 + 内容语义吻合 + 与 404 基线体积明显不同
#       防伪 200: SPA fallback 会把任意路径 200 成 HTML，所以 application/json 必须能被 json 解析才算命中

set -u
T="${1:-https://TARGET}"; T="${T%/}"
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
OUT=./nbm; mkdir -p "$OUT"
C(){ curl -sS -k --noproxy '*' -m 20 -A "$UA" "$@"; }

echo "[0] 阴性基线（随机路径，记录 404 的体积/CT 作为对照）"
C -o "$OUT/rand.html" -w 'rand  %{http_code} %{size_download}B %{content_type}\n' "$T/zzq_nx_$(date +%s)"

echo "[1] 主判定 /package.json"
C -D "$OUT/pkg.hdr" -o "$OUT/pkg.json" -w 'pkg   %{http_code} %{size_download}B %{content_type}\n' "$T/package.json"
sed -n '1,20p' "$OUT/pkg.hdr"
python3 - "$OUT/pkg.json" <<'PY'
import json,sys
try: d=json.load(open(sys.argv[1],encoding='utf-8',errors='replace'))
except Exception as e: print("NOT_JSON:",e,"=> 判阴性/伪200"); raise SystemExit(1)
print("name        :",d.get("name"))
print("version     :",d.get("version"))
print("description :",d.get("description"))
print("scripts     :",d.get("scripts"))
for k,v in (d.get("dependencies") or {}).items(): print(f"  dep {k}=={v}")
for k,v in (d.get("devDependencies") or {}).items(): print(f"  dev {k}=={v}")
PY

echo "[2] 构建配置 /webpack.config.js（entry=源码相对路径, output=产物目录）"
C -o "$OUT/webpack.config.js" -w 'webpack.config.js %{http_code} %{size_download}B %{content_type}\n' "$T/webpack.config.js"
grep -nE 'entry|output|path|filename|resolve' "$OUT/webpack.config.js" 2>/dev/null | head -20

echo "[3] 打包产物（按 output.filename 与实际目录多探几个候选）"
for p in /dist/bundle.js /js/bundle.js /Public/standart/web/dist/js/bundle.js; do
  printf '%-42s ' "$p"
  C -o "$OUT/bundle_$(basename $(dirname $p)).js" -w '%{http_code} %{size_download}B %{content_type}\n' "$T$p"
done
for f in "$OUT"/bundle_*.js; do
  [ -s "$f" ] || continue
  echo "-- $f"
  head -c 80 "$f" | tr -d '\n'; echo
  grep -oE 'sourceMappingURL=[^ */]+' "$f" | head -3
done

echo "[4] node_modules 整树（用 package.json 的 dependencies 名单逐个探，不盲扫）"
for p in jquery lodash webpack glob moment highcharts systemjs; do
  printf '/node_modules/%-10s ' "$p"
  C -o "$OUT/nm_$p.json" -w '%{http_code} %{size_download}B %{content_type}\n' "$T/node_modules/$p/package.json"
done
echo "-- 版本与构建机路径（_where/_args）"
for f in "$OUT"/nm_*.json; do
  [ -s "$f" ] || continue
  v=$(grep -oE '"version": *"[^"]+"' "$f" | head -1)
  w=$(grep -oE '"(_where|_args)": *[^,]*' "$f" | head -1)
  echo "$(basename $f): $v $w"
done
printf '/node_modules/.bin/webpack   '
C -o /dev/null -w '%{http_code} %{size_download}B %{content_type}\n' "$T/node_modules/.bin/webpack"

echo "[5] 同目录其它构建残留（一个命中通常不止一个）"
for f in package-lock.json npm-shrinkwrap.json yarn.lock bower.json tsconfig.json typings.json \
         .babelrc README.md .env .npmrc; do
  printf '%-22s ' "$f"
  C -o /dev/null -w '%{http_code} %{size_download}B %{content_type}\n' "$T/$f"
done

# ===== 实测样本（2026-11-18/19, https://www.oyunfor.com, CF + LiteSpeed, 零凭据）=====
# /package.json        -> HTTP/2 200, 1483B, application/json
#   {"version":"1.0.0","name":"RevenueTracker","description":"A angular 2 app",
#    "scripts":{"build":"webpack","preinstall":"npm i -g bower","postinstall":"typings install"},
#    "dependencies":{"@angular/core":"2.0.0-rc.1","systemjs":"0.19.26","highcharts":"^4.2.3",...}}
#   响应头 last-modified: Tue, 19 Mar 2019 => 多年前构建产物长期残留
# /webpack.config.js   -> 200, 541B, application/x-javascript
#   entry: ['./Public/standart/web/dist/wjs/custom.js','.../sepet.js','.../app.js']
#   output: path.resolve(__dirname,'Public/standart/web/dist/js/'), filename 'bundle.js'
# /dist/bundle.js      -> 200, 38812B, /******/ (function(modules) { // webpackBootstrap
# /node_modules/jquery/package.json -> 200, 3515B, "_args":[["jquery@3.3.1"]], "_where":"C:\\bootstrap-webpack"
# /node_modules/webpack/package.json -> 200, webpack 4.29.6, "_where":"C:\\bootstrap-webpack"
# /node_modules/lodash|glob/package.json -> 200; /node_modules/.bin/webpack -> 200, 315B
#
# 情报用法：
#  a) name/description 反推内部系统（RevenueTracker=营收/报表面板）-> 探 /revenuetracker、内部子域、同源后台
#  b) dependencies 精确版本 -> 对照 CVE（Angular 2.0.0-rc.1 / systemjs 0.19.26 / webpack 4.29.6 均为老版本）
#  c) webpack entry 的 ../wjs/*.js 路径 -> 直接命中源码目录，若静态可读则拿到未混淆业务源码
#  d) _where 的 Windows 盘符路径 = 构建机/运维指纹（不代表可写）