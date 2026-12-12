#!/usr/bin/env bash
# gcs_anon_bucket_probe.sh
# Google Cloud Storage（XML API v2）桶「匿名可列举 + 对象匿名可读」判定脚本
#
# 用法：
#   BUCKET=<桶名> bash gcs_anon_bucket_probe.sh [max-keys=100] [最多翻页数=3]
#   BUCKET=<桶名> SAMPLE=3 bash gcs_anon_bucket_probe.sh        # SAMPLE = 抽样下载的对象数
# 依赖：curl（Windows 用 git-bash 自带 curl 或 curl.exe 均可），全程零凭据、只读。
# 纪律：不要 PUT / DELETE / 改 ACL；不要全量下载桶内对象（抽样 10~20 个足够定性）。
#
# 前置条件
#   1) 目标桶名已知（来自前端代码、APK、配置文件、JS bundle、CI 日志等）。
#   2) 无需任何凭据 / Cookie / Referer；公网 HTTP 客户端即可。
#
# 判据（三条同时成立 = 未授权数据暴露）
#   a) GET https://storage.googleapis.com/<BUCKET>?list-type=2&max-keys=100
#      → HTTP 200 + Content-Type: application/xml + 正文含 <ListBucketResult>、<KeyCount>、<IsTruncated>
#   b) 取 <Key> 直读 https://storage.googleapis.com/<BUCKET>/<KEY>
#      → HTTP 200 + 真实业务 Content-Type（image/jpeg、application/pdf）+ Cache-Control: public
#   c) 内容确为业务数据（PII/回执/身份件/内部文档），不是公开素材（用 OCR/文件头/抽样人工看）
#   补充：桶级配置 storage/v1/b/<BUCKET> 返回 401、?acl / ?cors 返回 403，只说明桶级 IAM 没开，
#         不代表不可读——真正的判据是 (a)(b) 两步的 200 与对象内容。
#
# 常见误判 / 失败原因
#   - 只打桶根 https://storage.googleapis.com/<BUCKET> 得 403 AccessDenied，就下结论"不可列举"：
#     必须带上 ?list-type=2（v2 列举）。老式 v1 风格 ?prefix=&marker= 也一并试。
#   - 只取到 100 / 1000 条就以为穷尽：看 <IsTruncated>，true 就必须带 <NextContinuationToken>
#     翻页（脚本已做），否则漏掉大部分对象。
#   - 200 但正文是 HTML/SPA/JSON：说明该名字被前端托管或 CDN 占用，不是纯对象桶；
#     看 Server 头（GCS 为 UploadServer）、x-goog-* 头、以及有没有 <Error><Code> 来区分。
#   - 对象 GET 返回 404 <Code>NoSuchKey</Code>：键名错/对象已删；GCS 不会对不存在的键返回 200。
#   - 本机 DNS 是 fake-IP 或全局代理：一律 curl --noproxy "*"；需要钉 IP 时用
#     --resolve storage.googleapis.com:443:<A记录>（GCS 的 A 会变，先 DoH 现查，别写死）。
#   - 桶名与目标业务无直接关联时（第三方供应商 / 外包 / 遗留项目），先确认授权范围再定性，
#     否则很容易把别人的资产写成目标的漏洞。
#   - 桶里是 uuid 命名的对象：键不可猜，只能靠列举或别处泄露；能列举才是最值钱的那一步。

set -u

BUCKET="${BUCKET:?用法: BUCKET=<桶名> bash $0 [max-keys] [pages]}"
MAX="${1:-100}"
PAGES="${2:-3}"
SAMPLE="${SAMPLE:-1}"
OUT="${OUT:-gcs_probe_out}"
BASE="https://storage.googleapis.com"
UA="Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36"

mkdir -p "$OUT"
CURL=(curl -sS --noproxy "*" -A "$UA" --max-time 30)

echo "== [0] 基线：桶根（不带 list-type） =="
code="$("${CURL[@]}" -o "$OUT/base.xml" -w '%{http_code}' "$BASE/$BUCKET")"
echo "  GET /$BUCKET -> HTTP $code  $(head -c 160 "$OUT/base.xml" | tr -d '\n')"

echo "== [1] 匿名列举：GET ?list-type=2&max-keys=$MAX =="
"${CURL[@]}" -G "$BASE/$BUCKET" \
  --data-urlencode "list-type=2" --data-urlencode "max-keys=$MAX" \
  -o "$OUT/page1.xml" -D "$OUT/page1.hdr" \
  -w '  HTTP %{http_code}  %{size_download}B  %{content_type}\n'
if grep -q '<ListBucketResult' "$OUT/page1.xml"; then
  echo "  [+] 匿名可列举（命中 <ListBucketResult>）"
else
  echo "  [-] 无 <ListBucketResult> —— 不可列举，或返回的是错误页/前端页"
  head -c 300 "$OUT/page1.xml"; echo
fi
grep -o '<KeyCount>[0-9]*</KeyCount>' "$OUT/page1.xml" | head -1
grep -o '<IsTruncated>[a-z]*</IsTruncated>' "$OUT/page1.xml" | head -1

echo "== [2] 翻页收集键（最多 $PAGES 页，每页 $MAX） =="
: > "$OUT/keys.txt"
TOKEN=""
i=1
while [ "$i" -le "$PAGES" ]; do
  ARGS=(-G "$BASE/$BUCKET" --data-urlencode "list-type=2" --data-urlencode "max-keys=$MAX")
  [ -n "$TOKEN" ] && ARGS+=(--data-urlencode "continuation-token=$TOKEN")
  "${CURL[@]}" "${ARGS[@]}" -o "$OUT/page$i.xml" || break
  n=$(grep -o '<Key>[^<]*</Key>' "$OUT/page$i.xml" | wc -l | tr -d ' ')
  grep -o '<Key>[^<]*</Key>' "$OUT/page$i.xml" | sed 's:<Key>::; s:</Key>::' >> "$OUT/keys.txt"
  TRUNC=$(grep -o '<IsTruncated>[a-z]*</IsTruncated>' "$OUT/page$i.xml" | sed 's/<[^>]*>//g' | head -1)
  TOKEN=$(grep -o '<NextContinuationToken>[^<]*</NextContinuationToken>' "$OUT/page$i.xml" \
          | sed 's:<NextContinuationToken>::; s:</NextContinuationToken>::' | head -1)
  echo "  page$i: keys=$n truncated=${TRUNC:-?} token=${TOKEN:0:20}"
  [ "${TRUNC:-false}" = "true" ] && [ -n "$TOKEN" ] || break
  i=$((i+1))
done
sort -u "$OUT/keys.txt" -o "$OUT/keys.txt"
echo "  累计唯一键：$(wc -l < "$OUT/keys.txt" | tr -d ' ')"
echo "  样本（含扩展名分布）："
head -5 "$OUT/keys.txt" | sed 's/^/    /'
sed 's/.*\.//' "$OUT/keys.txt" | sort | uniq -c | sort -rn | head -5 | sed 's/^/    /'

echo "== [3] 匿名对象直读（抽样 $SAMPLE 个） =="
head -n "$SAMPLE" "$OUT/keys.txt" | while IFS= read -r k; do
  [ -z "$k" ] && continue
  b=$(basename "$k")
  "${CURL[@]}" -o "$OUT/obj_$b" -D "$OUT/obj_$b.hdr" \
    -w "  GET /$BUCKET/$k -> HTTP %{http_code}  %{size_download}B  %{content_type}\n" \
    "$BASE/$BUCKET/$k"
  grep -iE '^(cache-control|etag|accept-ranges|x-goog-storage-class):' "$OUT/obj_$b.hdr" | sed 's/^/    /'
done

echo "== [4] 边界：桶级配置 / CORS（区分「对象 ACL 放开」与「整桶 IAM 放开」） =="
for u in "https://storage.googleapis.com/storage/v1/b/$BUCKET" "$BASE/$BUCKET?acl" "$BASE/$BUCKET?cors"; do
  printf '  %-60s ' "$u"
  "${CURL[@]}" -o /dev/null -w 'HTTP %{http_code}\n' "$u"
done
K1=$(head -1 "$OUT/keys.txt")
if [ -n "$K1" ]; then
  "${CURL[@]}" -o /dev/null -D "$OUT/cors.hdr" -H 'Origin: https://evil.example.com' "$BASE/$BUCKET/$K1"
  if grep -qi '^access-control-allow' "$OUT/cors.hdr"; then
    echo "  [+] 对象读开放了 CORS（浏览器可直接跨域取）"
  else
    echo "  [-] 无 Access-Control-Allow-* 头：CORS 未开放，但 curl/服务端仍可直读（不影响数据暴露定性）"
  fi
fi

echo
echo "== 结论速记 =="
echo "  a) 可列举  -> 见 [1]/[2] 的 <ListBucketResult> 与键数量"
echo "  b) 可直读  -> 见 [3] 的 200 + 真实 Content-Type"
echo "  c) 内容是业务数据 -> 抽样 OCR/人工看 [3] 落盘文件（见下）"
echo "  证据落盘：$OUT/（page*.xml = 列举原文，*.hdr = 响应头，obj_* = 抽样对象）"

# ---- 内容判定（可选，用来证明"不是公开素材"）----
# pip install rapidocr_onnxruntime opencv-python-headless
# python - <<'PY'
# from rapidocr_onnxruntime import RapidOCR
# import glob
# eng = RapidOCR()
# for f in sorted(glob.glob("gcs_probe_out/obj_*"))[:18]:
#     if f.endswith(".hdr"): continue
#     r, _ = eng(f)
#     print(f, "|", " | ".join(x[1] for x in (r or [])))
# PY
# 只抽样 10~20 个；不要批量下载/OCR 全桶——既慢，也扩大了对个人数据的接触面。
# 定性要点：银行/支付回执、身份件、工单、内部报表等 → 个人数据批量暴露；
#           纯 logo/公开营销素材 → 不构成漏洞。OCR 命中手机号/姓名/账号/金额/交易号即可作证据。