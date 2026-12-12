#!/usr/bin/env bash
# 悬垂 CNAME → 已释放第三方 CDN 端点：定性 + 可抢注性边界判定
# 只读，不向 provider 提交任何认领请求。
# 用法: bash dangling_cname_check.sh <悬垂子域> <业务主域> [provider权威NS1] [provider权威NS2]
set -u
H="${1:?悬垂子域}"; MAIN="${2:?业务主域}"
NS1="${3:-ns1.lalcsafe.net}"; NS2="${4:-ns2.lalcsafe.net}"
WORK="${WORKDIR:-/opt/artex/data/sessions/conv-554}"; mkdir -p "$WORK"

echo "===== 1) CNAME 链 ====="
TGT=$(dig +short "$H" CNAME | head -1)
echo "$H -> ${TGT:-<no cname>}"
if [ -z "$TGT" ]; then echo "[!] 无 CNAME，改走悬空 A 记录流程(kb: dangling-a-record-recycled-ip-subdomain-takeover-verify)"; exit 0; fi

echo "===== 2) 目标在公共/权威解析器上的状态（必须全 NXDOMAIN）====="
for r in 1.1.1.1 8.8.8.8 "$NS1" "$NS2"; do
  st=$(dig @"$r" "$TGT" A +noall +comments +time=5 +tries=2 2>/dev/null | grep -oi 'status: [A-Z]*' | head -1)
  echo "$r -> ${st:-<no-answer/timeout>}"
done
echo "判据: 全部 NXDOMAIN = provider 侧已删配置(悬垂)；NOERROR/NODATA = hostname 仍被 provider 保留，不算悬垂"

echo "===== 3) 历史 TLS 证书（证明它曾真实在役，排除从未启用）====="
curl -s --max-time 25 "https://crt.sh/?q=${H}&output=json" \
 | python3 -c 'import json,sys
try:
    d=json.load(sys.stdin)
    for c in d[:8]: print(c.get("common_name"),c.get("not_before"),c.get("not_after"),c.get("issuer_name"))
    print("certs:",len(d))
except Exception as e: print("crt.sh parse err",e)'

echo "===== 4) 谁还在引用它（业务配置/前端 bundle）====="
curl -sk --max-time 25 -o "$WORK/cd.json" -w 'HTTP %{http_code} %{size_download}B\n' "https://${MAIN}/cocos/config_data.json"
# 该框架: base64 -> AES-128-ECB key=thanks,pig4cloud（见 kb: 白标博彩-saas-大厅前端硬编码-aes...）
python3 - "$WORK/cd.json" "$H" <<'PY'
import base64,sys
path,h=sys.argv[1],sys.argv[2]
raw=open(path,'rb').read().strip()
try:
    from cryptography.hazmat.primitives.ciphers import Cipher,algorithms,modes
    txt=base64.b64decode(raw)
    d=Cipher(algorithms.AES(b'thanks,pig4cloud'),modes.ECB()).decryptor()
    out=(d.update(txt)+d.finalize())
    out=out[:-out[-1]]                       # strip PKCS7
    s=out.decode('utf-8','replace')
    i=s.find('gossipOssCommonDomainConfig')
    print('引用命中:', h in s)
    if i>=0: print(s[i:i+300])
except Exception as e:
    print('非该框架加密或解密失败:',type(e).__name__,e)
PY

echo "===== 5) 阴性对照 A: provider 是否泛解析 ====="
ZONE=$(echo "$H" | awk -F. '{print $(NF-2)"."$(NF-1)"."$NF}')
R="zz-random-$(date +%s)"
dig @"1.1.1.1" "${R}.${ZONE}" A +noall +comments | grep -oi 'status: [A-Z]*'
echo "判据: NXDOMAIN = 无泛解析（第三方无法用任意 hostname 顶上）"

echo "===== 6) 阴性对照 B: 目标 hash 是否可由域名确定推导 ====="
PREFIX=$(echo "$TGT" | cut -d. -f1)
echo "target-hash=$PREFIX"
echo "本地按常见推导试算，与 target-hash 比对："
printf '%s' "$H"          | md5sum | sed 's/^/md5(H)   /'
printf '%s' "$MAIN"       | md5sum | sed 's/^/md5(main)/'
echo "若 target-hash 命中任一推导值 → 可自行算出并抢注；否则视为 provider per-provision 随机值，不可确定复现"

echo "===== 7) provider 主域持有状态 ====="
whois byteshieldcdn.com 2>/dev/null | grep -Ei 'expiry|expiration|paid-till|registrar:' | head -5

echo "===== 结论口径 ====="
echo "1+2 成立                     -> 悬垂 CNAME（端点已释放，前端仍引用）= 接管候选(medium)"
echo "再叠加 5=无泛解析 且 6=hash不可推导 且 7=provider域未过期 -> 第三方无法实际抢注，只报候选、不报已接管"