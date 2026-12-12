#!/usr/bin/env bash
# KDpay APK oss.pem -> 解密 S3 加密域名配置（只读）
# 用法: bash kdpay_oss_pem_s3_config_decrypt.sh <apk_url> <s3_index_url>
#   bash kdpay_oss_pem_s3_config_decrypt.sh \
#     'https://<分发子域>/KDpays.apk' \
#     'https://<bucket>.s3.ap-east-1.amazonaws.com/index01.txt'
# 依赖: curl unzip openssl base64 strings
set -euo pipefail

APK_URL="${1:?usage: $0 <apk_url> <s3_index_url>}"
IDX_URL="${2:?usage: $0 <apk_url> <s3_index_url>}"
W="$(mktemp -d)"
cd "$W"
echo "[*] workdir $W"

# ---- 1. 取包 ----
curl -sS --noproxy '*' -o KDpays.apk "$APK_URL"
ls -l KDpays.apk
file KDpays.apk || true

# ---- 2. 解出密钥并确认位长 ----
unzip -l KDpays.apk | grep -iE 'encrypt|\.pem' || { echo '[-] 未找到 encrypt/*.pem，APK 结构可能变了'; exit 1; }
unzip -o -q KDpays.apk 'assets/flutter_assets/assets/encrypt/*' -d apk
PEM_DIR=apk/assets/flutter_assets/assets/encrypt
echo "[*] oss.pem 首行: $(head -1 "$PEM_DIR/oss.pem")"
openssl rsa -in "$PEM_DIR/oss.pem" -noout -text 2>/dev/null | head -2   # 期望 2048 bit

# ---- 3. 取密文并解密 ----
curl -sS --noproxy '*' "$IDX_URL" -o idx.txt
echo "[*] ciphertext bytes(base64 text) = $(wc -c < idx.txt)"
base64 -d idx.txt > idx.bin
SZ=$(wc -c < idx.bin)
echo "[*] ciphertext bytes(bin) = $SZ"
if [ $((SZ % 256)) -ne 0 ]; then
  echo "[-] 密文长度不是 256 的整数倍: $SZ"
  exit 1
fi

# 单块用 pkeyutl；多块则按 256 字节切分逐块解后拼接
split -b 256 -d idx.bin part_
: > plain.txt
for f in part_*; do
  openssl pkeyutl -decrypt -inkey "$PEM_DIR/oss.pem" -in "$f" \
    -pkeyopt rsa_padding_mode:pkcs1 >> plain.txt || { echo "[-] $f 解密失败（密钥不匹配/密文损坏）"; exit 1; }
done

echo "[+] plaintext:"
cat plain.txt; echo
echo "[*] 判据: 逗号分隔的 URL/IP 列表即为前端域名引导链"
echo "[*] 下一步只发一条只读探测确认网关存活，例如:"
echo "    curl -sS --noproxy '*' -X POST 'http://<解出IP>/<前缀>/policy/getAppVersion' -d '{}'"
echo "    # 期望 {\"message\":\"Please upgrade to encrypted requests.\",\"code\":426}"
echo "[!] 全程只读：不要向桶 PUT、不要扫解出的 IP 段"