#!/usr/bin/env bash
# GCS 平铺型桶「品牌名置换枚举 + 匿名 ListBucket/GetObject」验证脚本（只读）
# 用法: ARTEX_UA='Mozilla/5.0 ...' ./gcs_brand_permutation_bucket_anon_list.sh nairabet
# 说明: 全部请求零 Cookie / 零 Authorization / 零签名；--noproxy '*' 直连防止代理污染 XML。
set -u
UA="${ARTEX_UA:-Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/120 Safari/537.36}"
SEED="${1:-}"
[ -z "$SEED" ] && { echo "usage: $0 <brand-seed>"; exit 1; }
API="https://storage.googleapis.com"

# ---------- 0) 阴性对照：必须先确认对照是真 404 ----------
echo "[*] negative control"
curl -s --noproxy '*' -A "$UA" -o /dev/null -w '  nonexist-bucket -> %{http_code}\n' \
  "$API/zzq-nonexist-bucket-9f3a-2026/?max-keys=1"

# ---------- 1) 品牌名置换枚举 ----------
echo "[*] permutation enum on seed=$SEED"
CANDIDATES=""
for s in -cdn -assets -static -staging-cdn -africa-cdn -dev -ui -media -img; do
  CANDIDATES="$CANDIDATES ${SEED}${s}"
done
CANDIDATES="$CANDIDATES cdn-${SEED} static-${SEED} assets-${SEED}"
HIT=""
for b in $CANDIDATES; do
  rc=$(curl -s --noproxy '*' -A "$UA" -o /dev/null -w '%{http_code}' "$API/$b/?max-keys=1")
  case "$rc" in
    200) echo "  [200 LIST-OPEN] $b"; HIT="$b" ;;
    403) echo "  [403 exists, list closed] $b" ;;
    404) : ;;   # 桶名不存在，静默
    *)   echo "  [$rc ?] $b" ;;
  esac
done
[ -z "$HIT" ] && { echo "[-] no 200 bucket for seed $SEED"; exit 0; }

# ---------- 2) 一发定性 ----------
echo "[*] verify ListBucket on $HIT"
curl -s --noproxy '*' -A "$UA" -D - -o /tmp/lb_head.xml "$API/$HIT/?max-keys=2" | head -5
grep -o '<Name>[^<]*</Name>' /tmp/lb_head.xml
grep -o '<IsTruncated>[^<]*</IsTruncated>' /tmp/lb_head.xml

# ---------- 3) 全量枚举（无 delimiter，marker 翻页） ----------
echo "[*] full enumeration"
: > /tmp/all_keys.txt
marker=""
for i in $(seq 1 50); do
  url="$API/$HIT/?max-keys=1000"
  [ -n "$marker" ] && url="$url&marker=$marker"
  curl -s --noproxy '*' -A "$UA" "$url" -o /tmp/page.xml
  grep -o '<Key>[^<]*</Key>' /tmp/page.xml | sed 's#</\?Key>##g' >> /tmp/all_keys.txt
  tr=$(grep -o '<IsTruncated>[^<]*</IsTruncated>' /tmp/page.xml | sed 's/<[^>]*>//g')
  [ "$tr" != "true" ] && break
  marker=$(grep -o '<Key>[^<]*</Key>' /tmp/page.xml | tail -1 | sed 's#</\?Key>##g')
  # URL 编码最小集
  marker=$(printf '%s' "$marker" | sed 's/ /%20/g')
done
echo "  total objects: $(wc -l < /tmp/all_keys.txt)"
echo "  ext distribution:"; sed 's/.*\.//' /tmp/all_keys.txt | sort | uniq -c | sort -rn | head

# ---------- 4) 对象级 GetObject 抽样 ----------
echo "[*] sample GetObject"
k=$(head -1 /tmp/all_keys.txt)
curl -s --noproxy '*' -A "$UA" -o /dev/null \
  -w "  get -> %{http_code} %{size_download}B %{content_type}\n" \
  "$API/$HIT/$k"

# ---------- 5) vhost 通道复核 ----------
echo "[*] vhost channel"
curl -s --noproxy '*' -A "$UA" "$HIT.storage.googleapis.com/?max-keys=1" \
  | grep -o '<Name>[^<]*</Name>'

# ---------- 6) 桶元数据（期望 403，200 则另记配置泄露） ----------
echo "[*] bucket metadata"
for p in cors websiteConfig acl; do
  curl -s --noproxy '*' -A "$UA" -o /dev/null -w "  ?$p -> %{http_code}\n" "$API/$HIT/?$p"
done

# ---------- 7) 归属判定 ----------
echo "[*] attribution (brand strings inside keys)"
grep -oE "$SEED[a-zA-Z0-9_-]*" /tmp/all_keys.txt | sort | uniq -c | sort -rn | head -10