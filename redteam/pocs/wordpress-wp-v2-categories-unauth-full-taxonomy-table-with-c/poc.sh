#!/usr/bin/env bash
# WordPress 核心 REST /wp-json/wp/v2/categories 未鉴权全量分类表导出 + 阴性对照
# 用法: T=https://target.example ./wp_v2_categories_unauth_dump.sh
# 只读，无需任何凭据。默认 1s 间隔，避免触发 CDN/WAF 限速。

set -u
T="${T:-https://TARGET}"
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36'
OUT="${OUT:-/opt/artex/data/sessions/conv-593/wp_categories_$(echo "$T" | tr -c 'a-zA-Z0-9' '_')}"
mkdir -p "$OUT"

echo "=== [1] 单点确认：/wp-json/wp/v2/categories ==="
curl -sk -D "$OUT/hdr_cat.txt" -o "$OUT/cat_p1.json" -A "$UA" \
  "$T/wp-json/wp/v2/categories?per_page=100&orderby=count&order=desc"
grep -iE '^(HTTP/|x-wp-total)' "$OUT/hdr_cat.txt"

TOTAL=$(grep -i '^x-wp-total:' "$OUT/hdr_cat.txt" | tr -dc '0-9')
PAGES=$(grep -i '^x-wp-totalpages:' "$OUT/hdr_cat.txt" | tr -dc '0-9')
echo "x-wp-total=${TOTAL:-?} x-wp-totalpages=${PAGES:-?}"

if [ -z "${TOTAL:-}" ]; then
  echo "[!] 无 x-wp-total 头 —— 鉴权或路由被拦，检查是否 401/404，见 usage 的失败原因"
fi

echo "=== [2] 分页拉全 ==="
p=2
while [ "$p" -le "${PAGES:-0}" ]; do
  sleep 1
  curl -sk -o "$OUT/cat_p$p.json" -A "$UA" \
    "$T/wp-json/wp/v2/categories?per_page=100&orderby=count&order=desc&page=$p"
  echo "  page=$p -> $(wc -c < "$OUT/cat_p$p.json") bytes"
  p=$((p+1))
done

echo "=== [3] 计数校验 ==="
python3 - "$OUT" <<'PY'
import glob, json, sys
files = sorted(glob.glob(sys.argv[1] + "/cat_p*.json"),
               key=lambda f: int(''.join(c for c in f.rsplit('cat_p',1)[1] if c.isdigit()) or 0))
rows = []
for f in files:
    try:
        d = json.load(open(f))
    except Exception:
        continue
    if isinstance(d, list):
        rows += d
print("拿到的分类条数:", len(rows))
print("sum(count) =", sum(int(x.get("count") or 0) for x in rows))
for x in sorted(rows, key=lambda x: -(x.get("count") or 0))[:5]:
    print("  id=%-8s count=%-7s %-30s %s" % (x.get("id"), x.get("count"), x.get("slug"), x.get("name")))
json.dump(rows, open(sys.argv[1] + "/categories_all.json", "w"), ensure_ascii=False, indent=1)
PY

echo "=== [4] 阴性对照：同主机其它 wp/v2 核心路由 ==="
for ep in tags users posts pages media comments search types taxonomies batch oembed; do
  code=$(curl -sk -o /dev/null -w '%{http_code}' -A "$UA" "$T/wp-json/wp/v2/$ep?per_page=5")
  echo "  /wp-json/wp/v2/$ep -> $code"
  sleep 1
done

echo "=== [5] 旧式 rest_route 写法（wp-json 被重写时的退路）==="
curl -sk -o /dev/null -w '  ?rest_route -> %{http_code}\n' -A "$UA" \
  "$T/?rest_route=/wp/v2/categories&per_page=1"

echo "结果目录: $OUT"