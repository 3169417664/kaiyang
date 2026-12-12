#!/usr/bin/env bash
# 静态站点 docroot 遗留备份/源码包 匿名可下载 探测脚本（只读 HEAD，不落盘正文）
# 用法: SITE=smart-listing.io IP=49.12.4.167 bash docroot_bk_zip_probe.sh
set -u
SITE="${SITE:?SITE=域名}"
IP="${IP:?IP=源站IP}"
UA="${ARTEX_UA:-Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36}"
H=(-H "Host: $SITE" -H 'X-Forwarded-Proto: https' -A "$UA")

head_one() { # $1=path
  local p="$1" out
  out=$(curl -sS -I --noproxy '*' --max-time 15 "${H[@]}" "http://$IP$p" 2>/dev/null)
  local code cl ct etag
  code=$(printf '%s\n' "$out" | awk 'NR==1{print $2}')
  cl=$(printf '%s\n' "$out"   | awk -F': ' 'tolower($1)=="content-length"{print $2}' | tr -d '\r')
  ct=$(printf '%s\n' "$out"   | awk -F': ' 'tolower($1)=="content-type"{print $2}'  | tr -d '\r')
  etag=$(printf '%s\n' "$out" | awk -F': ' 'tolower($1)=="etag"{print $2}'          | tr -d '\r')
  # nginx ETag "<mtime-hex>-<size-hex>"：解出第二段与 Content-Length 比对
  local etsize="" mark=""
  if [ -n "$etag" ]; then
    local hexsz="${etag##*-}"; hexsz="${hexsz%\"}"
    case "$hexsz" in
      *[!0-9a-fA-F]*) : ;;
      *) etsize=$((16#$hexsz)); [ -n "$cl" ] && [ "$etsize" = "$cl" ] && mark="  <== ETag尺寸自洽" ;;
    esac
  fi
  printf '%-34s %-4s len=%-10s etag=%-16s %s%s\n' "$p" "${code:-ERR}" "${cl:-?}" "${etag:--}" "${ct:--}" "$mark"
}

echo "== 基线（应 404，用于校准 404 页体积） =="
head_one "/zzz-not-exist-$$.html"

echo "== 备份/源码包候选 =="
BRAND=$(printf '%s' "$SITE" | cut -d. -f1)
for f in index.html.bk index.html.bak index.htm.bk index.php.bk \
         "$BRAND-site.zip" "$BRAND.zip" site.zip www.zip web.zip dist.zip src.zip backup.zip \
         site.tar.gz www.tar.gz backup.tar.gz; do
  head_one "/$f"
done

echo "== 阴性对照（docroot 边界） =="
head_one "/$BRAND-site/"     # 目录列举，预期 403
head_one "/${BRAND}_db.sql"  # 上层库导出，预期 404
head_one "/db.sql"
head_one "/backup.sql"

cat <<'NOTE'
判据：
  1) 200 且 Content-Length 量级合理（几十 KB~几十 MB）
  2) nginx ETag 第二段十六进制 == Content-Length（真实磁盘文件，非动态页）
  3) Content-Type 为 zip/octet-stream/gzip 而非 text/html
确认要正文时再单独 GET：
  curl -sS --noproxy '*' -H "Host: $SITE" -o site.zip "http://$IP/site.zip" && unzip -l site.zip
NOTE