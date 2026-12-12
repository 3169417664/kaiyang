#!/usr/bin/env bash
# S3 桶匿名 public-read-write 判定与可逆验证（List / ACL / PUT / GET / DELETE 五连 + 生产对象快照 + 收敛清理）
# 用法：BUCKET=game-logo [REGION=us-east-2] [ACL_ONLY=1] bash s3_anon_rw_probe.sh
# 纪律：只操作自建探针键；NEVER 覆盖/删除生产对象；结束逐一清理并核对 KeyCount。
set -u
BUCKET="${BUCKET:?need BUCKET}"
BASE="https://${BUCKET}.s3.amazonaws.com"
[ -n "${REGION:-}" ] && [ "$REGION" != us-east-1 ] && BASE="https://${BUCKET}.s3.${REGION}.amazonaws.com"
CURL="curl -sk --noproxy '*' --max-time 25"
STAMP=$(date +%s)
KEY="artex-poc-${STAMP}.html"
BODY="<html><body>ARTEX-POC-${STAMP}</body></html>"
CREATED=()

# ---------- [0] 桶存在/区域 ----------
echo "== [0] endpoint $BASE"
$CURL -D- -o /dev/null "$BASE/" | sed -n '1p;/x-amz-bucket-region/Ip'

# ---------- [1] 匿名 ListBucket + 生产对象快照 ----------
echo "== [1] list-type=2（基线快照）"
R=$($CURL "$BASE/?list-type=2&max-keys=1000")
if echo "$R" | grep -q '<ListBucketResult>'; then
  echo "[+] 匿名可列举："
  echo "$R" | grep -o '<Key>[^<]*</Key>' | sed 's/<[^>]*>//g'
  echo "$R" | tr '>' '>\n' | grep -E '<(Key|ETag|Size|LastModified)>' | head -60
  KCNT=$(echo "$R" | sed -n 's:.*<KeyCount>\([0-9]*\)</KeyCount>.*:\1:p')
  echo "[i] 基线 KeyCount=${KCNT:-?}"
else
  echo "[-] 不可匿名列举"; echo "$R" | head -c 300; echo
fi

# ---------- [2] 匿名 GetBucketAcl ----------
echo "== [2] GET /?acl"
$CURL -o acl.xml -w 'code=%{http_code}\n' "$BASE/?acl"
grep -o '<Grant>.*</Grant>' acl.xml 2>/dev/null | head -c 600; echo
echo "   注意：ACL 里看不到 AllUsers WRITE 不等于不可写，以 [3] 的实测 PUT 为准"

[ "${ACL_ONLY:-0}" = "1" ] && { echo "ACL_ONLY=1，退出"; exit 0; }

# ---------- [3] PUT 探针 ----------
printf '%s' "$BODY" > probe.html
PC=$($CURL -o /dev/null -w '%{http_code}' -X PUT --upload-file probe.html \
      -H 'Content-Type: text/html' "$BASE/$KEY")
echo "== [3] PUT $KEY -> $PC"
case "$PC" in
  200|204) CREATED+=("$KEY"); echo "[+] 桶可匿名写入（内容可控面已建立）" ;;
  403)     echo "[-] 只读（AccessDenied / SignatureDoesNotMatch 都按不可写处理，检查是否带了 Authorization 头）"; exit 0 ;;
  *)       echo "[?] 非预期状态 $PC"; exit 0 ;;
esac

# ---------- [4] 匿名读回，确认内容可控 ----------
echo "== [4] GET $KEY"
$CURL -D- "$BASE/$KEY" | sed -n '1,8p'
GOT=$($CURL "$BASE/$KEY")
[ "$GOT" = "$BODY" ] && echo "[+] 读回内容与写入逐字节一致 → 内容完全可控" || echo "[?] 读回内容不一致"

# ---------- [5] DELETE 自建键（证明可删 + 清理）----------
echo "== [5] DELETE $KEY"
DC=$($CURL -o /dev/null -w '%{http_code}' -X DELETE "$BASE/$KEY")
echo "delete -> $DC"; [ "$DC" = "204" ] || [ "$DC" = "200" ] && rm -f probe.html
$CURL -o /dev/null -w '  再 GET -> %{http_code}（期望 404）\n' "$BASE/$KEY"

# ---------- [6] 「可删任意对象」探针：删一个从不存在的随机键 ----------
NEK="artex-poc-neverexisted-${STAMP}.html"
NC=$($CURL -o /dev/null -w '%{http_code}' -X DELETE "$BASE/$NEK")
echo "== [6] DELETE 不存在键 $NEK -> $NC（204 = 具备 s3:DeleteObject，可删任意对象；无副作用）"

# ---------- [7] 收尾：核对 KeyCount 与生产对象未变 ----------
echo "== [7] 收尾快照"
R2=$($CURL "$BASE/?list-type=2&max-keys=1000")
echo "$R2" | sed -n 's:.*<KeyCount>\([0-9]*\)</KeyCount>.*:[i] 收尾 KeyCount=\1:p'
echo "$R2" | grep -o '<Key>[^<]*</Key>' | sed 's/<[^>]*>//g' | grep -i 'artex' && echo "[!] 仍有 artex 残留，手动清理" || echo "[+] 无 artex 残留"
echo "== 完成：请人工比对 [1] 与 [7] 的生产对象 ETag/Size/LastModified 是否完全一致"