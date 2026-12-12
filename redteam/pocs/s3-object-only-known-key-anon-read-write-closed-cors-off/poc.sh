#!/usr/bin/env bash
# S3 桶 posture 判定：已知对象键匿名直读 / 匿名不可列举 / 写面全封 / CORS 未开
# 参见：entry s3-object-only-known-key-anon-read-write-closed-cors-off
set -u
BUCKET="${BUCKET:?need BUCKET}"
REGION="${REGION:?need REGION}"
BASE="https://${BUCKET}.s3.${REGION}.amazonaws.com"
KNOWN_KEY="${KNOWN_KEY:?need KNOWN_KEY}"
OUT="${OUT:-out}"; mkdir -p "$OUT"
CURL="curl -sk --noproxy '*' --http1.1 --max-time 25"

# [0] 桶存在性/归属区：Server: AmazonS3 + 403 AccessDenied = 桶存在且不可列举
#     404 NoSuchBucket = 桶名/region 错；200 text/html = CDN/SPA 回落，不是 S3
$CURL -D- -o /dev/null "$BASE/?list-type=2&max-keys=1" | tee "$OUT/baseline.txt" | sed -n '1p;/^server:/Ip;/x-amz-bucket-region/Ip'

# [1] 列举判定：必须以 <ListBucketResult> 为准
L=$($CURL "$BASE/?list-type=2&max-keys=5")
echo "$L" | grep -q '<ListBucketResult>' && echo "[+] 可匿名列举" || echo "[-] 不可列举 → 只能靠已知 key"

# [2] 已知 key 匿名直读（不带任何 X-Amz-* 参数）
$CURL -D "$OUT/get_known.txt" -o "$OUT/known.bin" "$BASE/$KNOWN_KEY"
grep -Ei '^HTTP|^content-type|^content-length|^x-amz-server-side-encryption|^etag' "$OUT/get_known.txt"
file "$OUT/known.bin"
# [2b] Range 探针
$CURL -H 'Range: bytes=0-9' -D- -o /dev/null "$BASE/$KNOWN_KEY" | sed -n '1p;/^content-range/Ip'

# [3] 阴性对照：随机 key 必须 403
$CURL -o "$OUT/negative.txt" -w '%{http_code}\n' "$BASE/artex_no_such_key_$RANDOM"
head -c 200 "$OUT/negative.txt"; echo

# [4] 写面矩阵（全部应 403 243B AccessDenied）
PROBE="artex_probe_$RANDOM.html"
{
  for CT in text/html image/svg+xml image/png; do
    printf 'PUT new key [%s] -> ' "$CT"
    $CURL -o /dev/null -w '%{http_code}\n' -X PUT -H "Content-Type: $CT" --data '<!doctype html><title>PROBE</title>' "$BASE/$PROBE"
  done
  printf 'PUT overwrite existing key -> '
  $CURL -o /dev/null -w '%{http_code}\n' -X PUT -H 'Content-Type: text/html' --data 'X' "$BASE/$KNOWN_KEY"
  printf 'PUT + x-amz-acl: public-read -> '
  $CURL -o /dev/null -w '%{http_code}\n' -X PUT -H 'x-amz-acl: public-read' --data 'X' "$BASE/$PROBE"
  printf 'PUT + x-amz-content-sha256: UNSIGNED-PAYLOAD -> '
  $CURL -o /dev/null -w '%{http_code}\n' -X PUT -H 'x-amz-content-sha256: UNSIGNED-PAYLOAD' --data 'X' "$BASE/$PROBE"
  printf 'POST ?uploads -> '
  $CURL -o "$OUT/post_uploads.txt" -w '%{http_code}\n' -X POST "$BASE/?uploads"
  printf 'POST multipart/form-data -> '
  $CURL -o /dev/null -w '%{http_code}\n' -X POST -F "key=$PROBE" -F 'acl=public-read' -F 'file=@README.md;type=text/html' "$BASE/"
} | tee "$OUT/write_matrix.txt"

# [5] CORS 预检
$CURL -D- -o "$OUT/cors.txt" -X OPTIONS -H 'Origin: https://example.com' -H 'Access-Control-Request-Method: PUT' "$BASE/" | sed -n '1p;/access-control/Ip'
head -c 300 "$OUT/cors.txt"; echo

# ---------- 本次实测回显（2026-11-02，admin-asset-management / us-west-2）----------
# [1] GET /?list-type=2&max-keys=5 -> 403  243B  <Code>AccessDenied</Code>  x-amz-bucket-region: us-west-2
# [2] GET /ba78b193-1e82-4fb5-adf1-2b94fdcbd73520260123080425_image
#       -> HTTP/1.1 200  Content-Type: image/png  Content-Length: 462986  x-amz-server-side-encryption: AES256
#     Range: bytes=0-9 -> 206  Content-Range: bytes 0-9/462986
#     另一键 36faec6e... 同样 200 / 448993
# [3] GET /artex_no_such_key_1793642565_image -> 403 <Code>AccessDenied</Code>
# [4] 8 类写手段（含 35 种路径前缀、四种 CT）-> 全 403 243B <Code>AccessDenied</Code>
#     POST /?uploads -> 403  "Anonymous users cannot initiate multipart uploads."
# [5] OPTIONS + ACRM: PUT -> 403 <Code>AccessForbidden</Code>
#     "CORSResponse: CORS is not enabled for this bucket."
# 同族另一桶 team-pulse（ap-south-1）同形态：known PDF 200 1733610B，PUT 与 OPTIONS 同上 403。