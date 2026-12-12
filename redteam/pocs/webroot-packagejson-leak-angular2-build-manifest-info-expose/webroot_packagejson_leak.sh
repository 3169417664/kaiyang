#!/usr/bin/env bash
# Web 根目录 package.json 泄露 -> 内部前端工程/依赖清单情报
# 用法: bash webroot_packagejson_leak.sh https://target.example
# 铁律: 必须 --noproxy '*' 直连；判据以 content-type=application/json + JSON 可解析为准

T="${1:-https://TARGET}"
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
OUT=./pkgout; mkdir -p "$OUT"

echo "[1] 主判定 GET $T/package.json"
curl -sS -k --noproxy '*' -m 20 -A "$UA" -D "$OUT/hdr.txt" -o "$OUT/pkg.json" \
  -w 'code=%{http_code} size=%{size_download} ct=%{content_type}\n' \
  "$T/package.json"
sed -n '1,25p' "$OUT/hdr.txt"

echo "[2] JSON 解析校验（解析失败 = 不是 package.json，判阴性）"
python3 - "$OUT/pkg.json" <<'PY'
import json,sys
try:
    d=json.load(open(sys.argv[1],encoding='utf-8',errors='replace'))
except Exception as e:
    print("NOT_JSON:",e); sys.exit(1)
print("name        :",d.get('name'))
print("version     :",d.get('version'))
print("description :",d.get('description'))
print("scripts     :",d.get('scripts'))
print("--- dependencies ---")
for k,v in (d.get('dependencies') or {}).items(): print(f"{k}=={v}")
print("--- devDependencies ---")
for k,v in (d.get('devDependencies') or {}).items(): print(f"{k}=={v}")
PY

echo "[3] 同目录其它构建残留扫描"
for f in package-lock.json npm-shrinkwrap.json yarn.lock bower.json tsconfig.json typings.json \
         webpack.config.js .babelrc README.md .env; do
  printf '%-22s ' "$f"
  curl -sS -k --noproxy '*' -m 12 -A "$UA" -o /dev/null \
    -w '%{http_code} %{size_download}B %{content_type}\n' "$T/$f"
done

# 实测样本（2026-11-18，www.<target> 根目录）：
#   HTTP/2 200  content-type: application/json  content-length: 1483
#   server: cloudflare / x-turbo-charged-by: LiteSpeed / last-modified: Tue, 19 Mar 2019 11:39:58 GMT
#   {"version":"1.0.0","name":"RevenueTracker","description":"A angular 2 app",
#    "scripts":{"build":"webpack","typings":"typings","preinstall":"npm i -g bower","postinstall":"typings install"},
#    "dependencies":{"@angular/core":"2.0.0-rc.1","highcharts":"^4.2.3","systemjs":"0.19.26", ...}}
# 结论: 内部营收/报表面板（RevenueTracker）的 Angular2 工程清单外泄，
#       可据此推断同源内部面板路径/子域，并对照老版本依赖的已知漏洞。