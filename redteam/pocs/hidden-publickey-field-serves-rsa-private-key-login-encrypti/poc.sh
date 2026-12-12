#!/usr/bin/env bash
# 隐藏字段 PublicKey 实为 RSA 私钥 —— 检测 + 提取 + 判据（+ 白标集群共享密钥横扫）
# 用法: bash rsa_privkey_hidden_field_check.sh https://<host> [登录路径,/默认 /Password/Index] [--resolve <源站IP>]
set -u
BASE="${1:?用法: $0 https://host [path] [--resolve IP]}"
PATHS=("/" "/Password/Index" "/Signup/Index")
[ $# -ge 2 ] && [ "${2:0:2}" != "--" ] && PATHS=("$2")
SRC=""; [ "${3:-}" = "--resolve" ] && SRC="${4:-}"
TMP=$(mktemp -d)

# 可选：--resolve 绕地域围栏（对每个请求加 Host 解析）
RSV=(); [ -n "$SRC" ] && { H=${BASE#https://}; H=${H%%/*}; RSV=(--resolve "$H:443:$SRC"); }

getkey() { # $1=url -> 打印 base64 值
  curl -sS -k --max-time 25 "${RSV[@]}" "$1" \
    | grep -o 'id="PublicKey"[^>]*value="[^"]*"' \
    | head -1 | sed 's/.*value="//;s/"$//' \
    | sed 's/&amp;/\&/g; s/&#43;/+/g; s/&quot;/"/g'
}

for p in "${PATHS[@]}"; do
  url="${BASE%/}$p"
  v=$(getkey "$url")
  [ -z "$v" ] && { echo "[MISS] $url 无 PublicKey 隐藏字段"; continue; }
  m=$(printf '%s' "$v" | md5sum | cut -d' ' -f1)
  echo "$v" | base64 -d > "$TMP/k.pem" 2>/dev/null
  hdr=$(head -1 "$TMP/k.pem" 2>/dev/null)
  echo "[$url] len=${#v} md5=$m pem_head=$hdr"
  case "$hdr" in
    "-----BEGIN RSA PRIVATE KEY-----"|"-----BEGIN PRIVATE KEY-----")
        openssl rsa -in "$TMP/k.pem" -noout -text 2>/dev/null | head -1
        openssl rsa -in "$TMP/k.pem" -noout -check 2>&1 | head -1
        echo ">>> HIT: 私钥被下发，登录加密失效（PEM md5 $(md5sum "$TMP/k.pem" | cut -d' ' -f1)）"
        ;;
    "-----BEGIN PUBLIC KEY-----") echo ">>> SAFE: 下发的是公钥";;
    *) echo ">>> UNKNOWN: 需人工看 pem 内容";;
  esac
done

# 固定性判定：同一路径连取 3 次比 md5
echo "--- 固定性（同路径 x3） ---"
for i in 1 2 3; do
  getkey "${BASE%/}/Password/Index" | md5sum
  sleep 1
done

# 白标集群横扫：把兄弟品牌域逐个传入，md5 全相同 ⇒ 一把钥匙覆盖整个集群
# for h in aff.brandA.tld aff.brandB.tld aff.brandC.tld; do
#   printf '%-28s ' "$h"
#   curl -sk --resolve $h:443:$SRC "https://$h/Password/Index" \
#     | grep -o 'id="PublicKey"[^>]*value="[^"]*"' | sed 's/.*value="//;s/"$//' | md5sum
# done
echo "结果保存在 $TMP"