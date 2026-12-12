#!/usr/bin/env bash
# LiveHelperChat / 任意 PHP+Composer 站点：匿名依赖指纹取全集
# 用法：TARGET=livechat.example.com bash lhc_dep_fingerprint.sh
# 信道：本机有 HTTP 代理/TUN 时一律 --noproxy '*'；自签证书 -k；浏览器 UA 规避 CDN UA 白名单
set -u
TARGET="${TARGET:?用法: TARGET=<host> bash $0}"
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
C="curl -sS -k --noproxy * -m 25 -A $UA"
OUT="fp_${TARGET//[^a-zA-Z0-9]/_}"
mkdir -p "$OUT"

echo "== [0] 基线：排除伪 200 =="
$C -o /dev/null -w "  ctrl -> %{http_code} %{size_download}\n" \
  "https://$TARGET/zz-nonexist-$RANDOM.json"

echo "== [1] 根 composer.json：项目名 + 真实 vendor-dir =="
$C -o "$OUT/comp.json" -w "  composer.json -> %{http_code} %{size_download} %{content_type}\n" \
  "https://$TARGET/composer.json"

VD="vendor"
if python3 -c 'import json,sys;json.load(open(sys.argv[1]))' "$OUT/comp.json" 2>/dev/null; then
  python3 - "$OUT/comp.json" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
print("  name      :", d.get("name"))
print("  vendor-dir:", d.get("config",{}).get("vendor-dir","vendor"))
print("  require   :", d.get("require"))
PY
  VD=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1])).get("config",{}).get("vendor-dir","vendor"))' "$OUT/comp.json")
fi
echo "  -> 使用 vendor-dir=$VD"

echo "== [2] 安装清单 installed.json（注意 LiveHelperChat=$VD/composer/installed.json）=="
$C -o "$OUT/installed.json" \
  -w "  installed.json -> %{http_code} %{size_download} %{content_type}\n" \
  "https://$TARGET/$VD/composer/installed.json"
md5sum "$OUT/installed.json" 2>/dev/null || true
python3 - "$OUT/installed.json" <<'PY'
import json,sys
try:
    d=json.load(open(sys.argv[1]))
except Exception as e:
    print("  不可解析/不存在:", e); raise SystemExit
pk=d.get("packages", d if isinstance(d,list) else [])
print("  installed total =", len(pk))
for p in sorted(pk, key=lambda x: x.get("name","")):
    ref=str(p.get("source",{}).get("reference",""))[:12]
    print(f"  {p.get('name',''):42s} {str(p.get('version','')):16s} {ref}")
# dev 包判定：清单里不应出现 phpunit/mockery/faker/phpspec
names={p.get("name","") for p in pk}
print("  dev pkgs present:", sorted(n for n in names if any(k in n for k in ("phpunit","mockery","faker","phpspec"))))
PY

echo "== [3] 三件套补全 + 阴性对照（判断 dev-only CVE 有无适用面）=="
for f in composer.lock "$VD/composer/installed.json" "$VD/autoload.php" \
         "$VD/guzzlehttp/guzzle/composer.json" "$VD/phpunit/phpunit/composer.json"; do
  $C -o /dev/null -w "  /$f -> %{http_code} %{size_download}\n" "https://$TARGET/$f"
done

# 判据速记：
#  composer.json 200 + name=remdex/livehelperchat + vendor-dir=lib/vendor   => 项目身份与目录泄露
#  lib/vendor/composer/installed.json 200 + 27 项 name/version/source.ref   => 精确依赖指纹成立
#  phpunit/phpunit/composer.json 404 且 guzzle 200                          => 无 dev 包，phpunit eval-stdin 等无适用面
#  /vendor/ 或 /lib/vendor/ 目录 403 但 installed.json 200                  => deny 只盖目录索引，不影响结论
#  对照随机路径 200 且同尺寸                                                   => 伪 200，结论作废