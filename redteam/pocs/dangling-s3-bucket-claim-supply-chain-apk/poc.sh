#!/usr/bin/env bash
# 悬挂云资源判定：页面静态外链指向的对象存储桶是否已删除、桶名能否被第三方认领
# 只读：全程 GET/HEAD，不建桶、不上传、不改配置
# 用法：
#   PAGE=https://<domain>/googleAuth/download.html \
#   CANDIDATES="<bucket>:<region> <bucket2>:<region2>" \
#   bash dangling_bucket_probe.sh
set -u
PAGE="${PAGE:?set PAGE=https://<domain>/<path>/download.html}"
REGION_DEFAULT="${REGION_DEFAULT:-ap-southeast-1}"
C="curl -sS --max-time 20"

echo "=== [0] 抓页面，提取第三方对象存储/下载外链 ==="
$C "$PAGE" -o /tmp/page.html -D /tmp/page.hdr
head -3 /tmp/page.hdr
echo "--- title:"; grep -oE '<title>[^<]*</title>' /tmp/page.html | head -2
echo "--- 外链候选（人工确认后再判）:"
grep -oE 'https?://[^"'"'"' <>]+' /tmp/page.html \
  | grep -Ei 's3[.-]|amazonaws|aliyuncs|myqcloud|r2\.|blob\.core|\.oss-|\.cos\.' \
  | sort -u

# 从外链自动抽取 host，形如 <bucket>.s3.<region>.amazonaws.com / <bucket>.s3.amazonaws.com
AUTO=$(grep -oE 'https?://[^"'"'"' <>]+' /tmp/page.html \
  | sed -E 's#https?://([^/]+).*#\1#' \
  | grep -Ei '\.s3[.-]' | sort -u)
echo "--- 自动识别到的 S3 主机:"; echo "${AUTO:-<none>}"

# 手动指定优先；格式 bucket:region
[ -n "${CANDIDATES:-}" ] && echo "$CANDIDATES" | tr ' ' '\n' > /tmp/cands.txt || echo "$AUTO" > /tmp/cands.txt

echo
echo "=== [1] 逐桶判定（区域端点 vs 全局端点）==="
while read -r host; do
  [ -z "$host" ] && continue
  case "$host" in
    *:*) B="${host%%:*}"; R="${host##*:}";;
    *.s3.*.amazonaws.com) B="${host%%.s3.*}"; R="${host#*.s3.}"; R="${R%%.amazonaws.com}";;
    *.s3.amazonaws.com)   B="${host%%.s3.amazonaws.com}"; R="$REGION_DEFAULT";;
    *) B="$host"; R="$REGION_DEFAULT";;
  esac
  echo "--- bucket=$B region=$R"
  for url in "https://${B}.s3.${R}.amazonaws.com/" "https://${B}.s3.amazonaws.com/"; do
    body=$($C "$url" 2>/dev/null)
    code=$($C -o /dev/null -w '%{http_code}' "$url" 2>/dev/null)
    echo "    $url -> HTTP $code"
    echo "$body" | tr -d '\n' | head -c 300; echo
    case "$body" in
      *NoSuchBucket*)        echo "      => 该端点无此桶";;
      *PermanentRedirect*)   echo "      => 桶在其它 region（看 x-amz-bucket-region），按该 region 重测";;
      *.AccessDenied*|*AllAccessDisabled*) echo "      => 桶存在但禁止访问，不可认领";;
      *InvalidBucketName*)   echo "      => 桶名非法，此链接注册时即错";;
      *ListBucketResult*)    echo "      => 桶存在且可列，转匿名读判定";;
      *)                     echo "      => 非标准回显，人工看正文/头（CloudFront/CDN 前置会掩盖 NoSuchBucket）";;
    esac
    $C -D - -o /dev/null "$url" 2>/dev/null | grep -i 'x-amz-bucket-region\|server:\|x-cache' || true
  done
done < /tmp/cands.txt

echo
echo "=== [2] 判据汇总 ==="
cat <<'EOF'
悬挂成立（可被第三方认领）的充分条件：
  区域端点 404 NoSuchBucket  且  全局端点 404 NoSuchBucket
  —— 全局端点若返回 301 PermanentRedirect + x-amz-bucket-region，说明桶在别处仍存在，撤销"悬挂"结论。
常见误判：
  · 403 AccessDenied / bucket acl  -> 桶私有但存在，不是悬挂
  · 200 SPA 首页/XML 无关内容      -> CDN 或 S3 静态站点回落，不代表桶可被认领
  · 页面被 CDN 缓存旧版           -> 直接打源站或加随机 query 复核页面本身
  · 非 AWS 兼容存储（OSS/COS/R2/MinIO）语义不同，按各自 ListBucket/GetObject 错误码判（见 kb 条目 oss-listbucket-denied-getobject-allowed-anon-read-matrix）
EOF

echo
echo "=== [3] 交叉印证（有配置接口时必做）==="
echo 'curl -sS "https://<domain>/<config-api>" | grep -iE "download|apk|android|ios"'
echo '# 若配置接口给出的下载域名是另一个正常桶（对象 200），说明静态页链接是遗留未清理 → 提高结论置信度'

echo
echo "=== [4] 边界提醒 ==="
echo '# 未获书面授权：不要 register/create bucket，不要上传任何对象；只做状态判定'
echo '# <a href> 跨站直链取不到 Domain=<目标域> 的 Cookie，影响限于恶意文件投递，不是会话劫持'

# ---- 实测样例输出（脱敏） ----
# [0] https://www.aeget.com/googleAuth/download.html -> 200 / 3396B, title=下载谷歌验证器
#     <a href="https://koi-1.s3.ap-southeast-1.amazonaws.com/android/ggyzq_907293.apk" class="bg000">Android 本地下载</a>
# [1] https://koi-1.s3.ap-southeast-1.amazonaws.com/ -> 404 NoSuchBucket(BucketName=koi-1)
#     https://koi-1.s3.amazonaws.com/                -> 404 NoSuchBucket(BucketName=koi-1)
# [3] /pro/p/app/conf -> android_google_download = https://xexfiles.s3-accelerate.amazonaws.com/release/android/ga6.0.apk
#     该对象 200 / 16,212,034B / application/vnd.android.package-archive（存储链路正常，仅页面链接遗留）