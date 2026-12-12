#!/usr/bin/env bash
# 遗留静态文件跨品牌泄露探测：robots.txt / sitemap.xml / manifest.json
# 用法: bash legacy_static_cross_brand_probe.sh https://www.<DOMAIN>
#      也可对同组其它宿主重复执行，比对 sha 判断是否共用同一 web 根
# 性质: 全只读 GET，无凭据，匿名
set -u

BASE=${1:?usage: $0 https://host}
UA=${UA:-"Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"}
OUT=${OUT:-./legacy_static_out}
mkdir -p "$OUT"

sha() { sha256sum "$1" | cut -c1-16; }

echo "== [0] 阴性对照：SPA 兜底基线 =="
# SPA 站点对任意不存在路径都回 200 + 同一 HTML，必须先建立基线，
# 否则后面任何 200 都可能被误判成“存在的静态文件”。
R="zz_nonexist_$(date +%s)_$RANDOM"
curl -sS -A "$UA" -o "$OUT/baseline.html" \
  -D "$OUT/hdr_baseline.txt" \
  -w "BASELINE code=%{http_code} size=%{size_download} type=%{content_type}\n" \
  "$BASE/$R"
echo "BASELINE sha=$(sha "$OUT/baseline.html")"
# 变体同号验证：加后缀不应改变兜底页
for s in .html .htm .php .jsp .json .txt .xml; do
  curl -sS -A "$UA" -o "$OUT/var$s" -w "  var$s code=%{http_code} size=%{size_download} sha=%{size_download}\n" \
    "$BASE/$R$s" >/dev/null
  echo "  var$s sha=$(sha "$OUT/var$s")"
done

echo
echo "== [1] 三个高价值静态文件 =="
for f in robots.txt sitemap.xml manifest.json; do
  curl -sS -A "$UA" -o "$OUT/$f" -D "$OUT/hdr_$f.txt" \
    -w "$f code=%{http_code} size=%{size_download} type=%{content_type}\n" \
    "$BASE/$f"
  echo "  sha=$(sha "$OUT/$f")"
done

echo
echo "== [2] 判读 =="
BASE_SHA=$(sha "$OUT/baseline.html")
BASE_SIZE=$(wc -c < "$OUT/baseline.html")
for f in robots.txt sitemap.xml manifest.json; do
  s=$(sha "$OUT/$f"); z=$(wc -c < "$OUT/$f")
  if [ "$s" = "$BASE_SHA" ] || [ "$z" = "$BASE_SIZE" ]; then
    echo "[FALSE-POSITIVE] $f 与兜底页同 size/sha -> 不存在，只是 SPA 回落"
  else
    echo "[REAL FILE] $f size=$z sha=$s"
  fi
done

echo
echo "== [3] 跨品牌判据 =="
if [ -s "$OUT/sitemap.xml" ]; then
  echo "-- sitemap 中的域名（与本机 Host 不同即为跨品牌遗留）--"
  grep -oE '<loc>[^<]+</loc>' "$OUT/sitemap.xml" | sed 's/<[^>]*>//g' | \
    awk -F/ '{print $3}' | sort -u
  grep -oE '<loc>[^<]+</loc>' "$OUT/sitemap.xml" | sed 's/<[^>]*>//g' | head -20
fi
if grep -q '"Create React App Sample"' "$OUT/manifest.json" 2>/dev/null; then
  echo "[HIT] manifest.json 仍为 CRA 默认样例（构建流水线沿用模板，未定制）"
fi
if [ -s "$OUT/robots.txt" ]; then
  echo "-- robots.txt 全文 --"; cat "$OUT/robots.txt"
fi

cat <<'EOF'

== [4] 手动复核（curl 版，便于贴报告）==
BASE=https://www.<DOMAIN>
UA='Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 Chrome/120.0 Safari/537.36'
curl -sS -A "$UA" -D - "$BASE/zz_nonexist_q7x1" | head -20      # 兜底基线
curl -sS -A "$UA" "$BASE/robots.txt"                            # 46B 级小文件
curl -sS -A "$UA" "$BASE/sitemap.xml" | head -40                # 看 <loc> 域名
curl -sS -A "$UA" "$BASE/manifest.json"                         # 看 short_name/name
# 换同组宿主再跑一次，比 sha：
#   for h in www.<DOMAIN> exchange.<DOMAIN>; do
#     curl -sS "https://$h/robots.txt" | sha256sum; done
# 逐字节相同 => 共用同一 web 根 / 同一套部署产物

== [5] 失败/误判的常见原因 ==
1. 只 200 不看字节：SPA/CloudFront 对任何路径都回 200 首页 -> 全是假阳性。必须先建基线。
2. CDN 层自己返回 robots.txt（如 Cloudflare/Akamai 注入或回源失败页）：比对 content-type 与
   是否有真实 Sitemap 行；必要时直接打源站 IP 带 Host 头复核。
3. 被 WAF 拦成 403/412：换 UA、加 Accept: */*、必要时降到 http/1.1 重试；
   403 且 size 恒定 = WAF 页，不是“不存在”。
4. sitemap.xml 是压缩传输（Content-Encoding: gzip）导致 size 异常：
   用 --compressed 或比较解压后的 sha。
5. sitemap 本身就指向本站域名 -> 正常配置，不算跨品牌；只有指向【另一个品牌域】才成立。
6. manifest.json 若已被定制（含真实名称/图标），仅剩品牌归属这一条弱证据，降级为“技术指纹”。

== [6] 影响与升级路径（只读，不写不改）==
· 直接收益：品牌归属关系（同 origin 双品牌）、另一品牌的前端路由（/loadapp、/account/otc/index、
  /spot/trade/<pair>、/futures/contract/<type>/<pair>）、构建流水线沿用 CRA 模板。
· 可继续追的面：同 origin 下的 .js.map / asset-manifest.json / chunk 清单，看是否有未清理的
  旧品牌资源与残留配置；若两品牌共用 API 网关，可交叉验证接口是否互相可达。
· 危害定位：信息泄露 + 品牌混淆/钓鱼铺垫面，无凭据外泄时不要往 critical 报。
EOF
