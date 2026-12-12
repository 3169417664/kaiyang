#!/usr/bin/env bash
# /v1/media/<64hex>.<ext> 免鉴权读取验证（阳性 + 阴性对照）
# 用法: TARGET=www.v6k.top KNOWN_ID=<64hex> EXT=png bash v1_media_unauth_probe.sh
set -u
TARGET="${TARGET:-www.v6k.top}"
KNOWN_ID="${KNOWN_ID:?需要给一个有效媒体 ID(64hex)}"
EXT="${EXT:-png}"
BASE="https://${TARGET}"
ZERO=$(printf '0%.0s' $(seq 1 64))

probe () { # $1=label $2=url
  echo "== $1 =="
  echo "   GET $2  (无 Authorization / 无 Cookie)"
  curl -sS --noproxy '*' -D /tmp/hdr_$1.txt -o /tmp/body_$1.bin \
       -H 'User-Agent: Mozilla/5.0' -H 'Accept: */*' "$2"
  code=$(awk 'NR==1{print $2}' /tmp/hdr_$1.txt)
  ct=$(grep -i '^content-type:' /tmp/hdr_$1.txt | tr -d '\r' | cut -d' ' -f2-)
  sz=$(wc -c < /tmp/body_$1.bin)
  echo "   HTTP=$code  Content-Type=$ct  Bytes=$sz"
  echo "   首16字节(hex): $(head -c16 /tmp/body_$1.bin | xxd -p)"
  echo "   md5: $(md5sum /tmp/body_$1.bin | cut -d' ' -f1)"
}

# ---------- 1. 阳性：有效 ID，匿名取回 ----------
probe known "${BASE}/v1/media/${KNOWN_ID}.${EXT}"

# ---------- 2. 阴性对照：全零 ID，必须 404 ----------
probe zero  "${BASE}/v1/media/${ZERO}.${EXT}"

# ---------- 3. 判据 ----------
echo
echo "判据(四要素同时成立才算命中):"
echo "  a) 阳性 200，字节数 > 1024，Content-Type 为 image/png|image/jpeg|video/mp4 等真实二进制类型"
echo "  b) 阳性首字节魔数对得上: PNG=89504e47 / JPEG=ffd8ff / MP4(offset4)=66747970"
echo "  c) 阴性 404 且 body 含 \"task_not_found\"（排除全站 SPA 回落假 200）"
echo "  d) 全程无 Authorization / Cookie，且已 --noproxy '*'"

# ---------- 4. 批量：一份已知媒体 URL 列表逐条验 ----------
# while read -r u; do
#   curl -sS --noproxy '*' -o /tmp/b.bin -w "%{http_code} %{content_type} %{size_download} $u\n" "$u"
#   head -c8 /tmp/b.bin | xxd -p
# done < urls.txt