#!/usr/bin/env bash
# =============================================================================
# JSON-LD Organization.sameAs  ↔  App Store 实体归属一致性检查
#
# 目标：证明「官网 SSR 直出的结构化数据把某第三方 App 声明为本主体官方 App」
# 输入：站点根 URL
# 输出：sameAs 列表、每个商店条目的真实主体、官方真实包名、URL 引入时间线
# 性质：全程只读 GET；不要做任何商店侧写操作，不要真的去认领/发布任何包
#
# 判据（三条同时成立才成立，缺一即降级/证伪）：
#   1) sameAs 出现在服务端渲染的 HTML 里（curl 原始响应即可见，不执行 JS）
#   2) 该商店条目的开发者/运营主体 与 站点运营主体 不一致
#   3) 同数组存在指向自有 App 的对照条目，且官方下载/版本接口下发的仍是自有包
#      → 说明是「错配」，不是「白标/代运营/同集团第二品牌」
# =============================================================================
set -uo pipefail

TARGET="${1:-https://www.mgbx.com}"
TARGET="${TARGET%/}"
UA="${ARTEX_UA:-Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36}"
CURL="curl -sS -A $UA --noproxy *"     # 必须 --noproxy '*'，走代理会拿到中间层页
OUT="./jsonld_sameas_$$"; mkdir -p "$OUT"

echo "== [0] 前置：站点可达 =="
$CURL -o "$OUT/index.html" -D "$OUT/index.hdr" -w 'HTTP %{http_code} %{size_download}B\n' "$TARGET/"
grep -i 'content-security-policy\|server\|x-powered-by' "$OUT/index.hdr" | head -20

echo
echo "== [1] 原始 HTML 里是否有 SSR 直出的 jsonLd（不执行 JS）=="
# 常见形态：<script id="jsonLd" type="application/ld+json">[{"@type":"Organization"...}]</script>
grep -o 'id="jsonLd"' "$OUT/index.html" | head
python3 - "$OUT/index.html" "$OUT/organizations.json" <<'PY'
import json,re,sys
html=open(sys.argv[1],encoding='utf-8',errors='replace').read()
blocks=re.findall(r'<script[^>]+type="application/ld\+json"[^>]*>(.*?)</script>',html,re.S)
print(f"[+] application/ld+json blocks: {len(blocks)}")
orgs=[]
for b in blocks:
    try: d=json.loads(b)
    except Exception as e:
        print("[-] parse fail:",e); continue
    for it in (d if isinstance(d,list) else [d]):
        if isinstance(it,dict) and str(it.get('@type','')).endswith('Organization'):
            orgs.append(it)
            print("    name=",it.get('name'),"@id=",it.get('@id'))
            for u in it.get('sameAs',[]) or []:
                print("      sameAs:",u)
json.dump(orgs,open(sys.argv[2],'w'),ensure_ascii=False,indent=1)
PY

echo
echo "== [2] 商店条目真实主体（Play 包名 / App Store id）=="
python3 - "$OUT/organizations.json" > "$OUT/apps.txt" <<'PY'
import json,sys,re
orgs=json.load(open(sys.argv[1]))
seen=set()
for o in orgs:
    for u in o.get('sameAs',[]) or []:
        m=re.search(r'play\.google\.com/store/apps/details\?id=([\w.]+)',u)
        if m and m.group(1) not in seen:
            seen.add(m.group(1)); print("PLAY\t"+m.group(1)+"\t"+u)
        m=re.search(r'apps\.apple\.com/.*?/id(\d+)',u)
        if m and m.group(1) not in seen:
            seen.add(m.group(1)); print("AS\t"+m.group(1)+"\t"+u)
PY
cat "$OUT/apps.txt"

while IFS=$'\t' read -r kind key url; do
  [ -z "${kind:-}" ] && continue
  if [ "$kind" = "AS" ]; then
    echo "--- iOS id=$key ---"
    # 官方 iTunes Lookup：trackName / bundleId / sellerName 就是主体归属证据
    curl -sS --noproxy '*' "https://itunes.apple.com/lookup?id=$key&country=us&entity=software" \
      | python3 -c 'import json,sys;d=json.load(sys.stdin);r=d.get("results") or [];print("resultCount=",d.get("resultCount"));[print("  trackName=",x.get("trackName"),"| bundleId=",x.get("bundleId"),"| seller=",x.get("sellerName"),"| release=",x.get("releaseDate")) for x in r]'
  else
    echo "--- Play pkg=$key ---"
    # Play 详情页：<title> 与开发者名（页面为纯 HTML，含开发者/安装量/隐私政策域）
    curl -sS -A "$UA" --noproxy '*' "https://play.google.com/store/apps/details?id=$key&hl=en&gl=US" -o "$OUT/play_$key.html"
    grep -o '<title>[^<]*</title>' "$OUT/play_$key.html" | head -1
    grep -oE '(Morgan|Ltd|LIMITED|LLC|TECH|EXCHANGE)[^<"]{0,60}' "$OUT/play_$key.html" | sort -u | head -10
    echo "  (若拿到的是同意页/JS 壳，改用浏览器或 market:// 页面人工核对开发者名)"
  fi
done < "$OUT/apps.txt"

echo
echo "== [3] 站点自有官方包名（对照组，必须与 sameAs 里的不一致才对得上）=="
# 交易所常见：后端版本接口下发 APK 直链；或官网下载页的 apk/ipa 链接
for p in "/uc/p/app/version?platform=android" "/api/app/version?platform=android"; do
  echo "-- GET $p"
  curl -sS --noproxy '*' -H 'platform: web' -H 'version: 1.0.0' -H 'tenantId: 1' \
       "$TARGET$p" | head -c 600; echo
done
echo "  （取到 APK 后：unzip -p app.apk AndroidManifest.xml 需 aapt/binary 解析，"
echo "    或直接 aapt dump badging app.apk | head -3 取 package: name= 作为自有包名）"

echo
echo "== [4] 引入时间线（区分「长期遗留」vs「品牌化改写新写入」）=="
# Next.js 把 JSON-LD 放在 _app chunk 时，用 Wayback 取历史 chunk 对照
python3 - "$TARGET" <<'PY'
import sys,urllib.parse,urllib.request,json
t=sys.argv[1]; host=urllib.parse.urlparse(t).netloc
q=("http://web.archive.org/cdx/search/cdx?url=%s/_next/static/chunks/pages/_app-*.js"
   "&output=json&fl=timestamp,original,statuscode&collapse=digest&limit=200" % host)
try:
    rows=json.load(urllib.request.urlopen(q,timeout=60))[1:]
except Exception as e:
    print("[-] CDX fail:",e); rows=[]
for ts,orig,st in rows:
    print(ts,st,orig)
PY
echo "  （对首/中/末三个快照用 https://web.archive.org/web/<ts>id_/<orig> 取原始 JS，"
echo "    grep -o 'play.google.com/store/apps/details?id=[a-zA-Z0-9._]*' 看包名何时出现/变更）"

echo
echo "== 结论模板 =="
cat <<'EOF'
sameAs 中的 <pkg/id>  主体=<第三方开发者>  ⇒ 与本主体不符
sameAs 中的 <pkg/id>  主体=<本主体>        ⇒ 对照组（证明数组本身能写对）
官方下载接口 APK      包名=<自有包>        ⇒ 实际分发不受影响
Wayback 时间线         <旧构建>=模板值 / <新构建>=第三方包 ⇒ 错配引入窗口
定级：影响限于结构化数据→搜索/聚合器实体关联（实体混淆），真实下载不经 sameAs。
      若官方下载按钮本身就是 sameAs 里的链接，或商店条目为可被第三方更新的壳包，则上调。
EOF
echo "[*] 产物：$OUT"