#!/usr/bin/env bash
# 子域悬空 A 记录（IP 被回收后由第三方承载）验证脚本
# 用法: bash dangling_a_record_takeover.sh <子域> <主域>
# 例:   bash dangling_a_record_takeover.sh stats.mygiftcardsupply.com mygiftcardsupply.com
# 全程只读、零凭据；单线程，每步之间 sleep 2 避免触发风控。
set -u

SUB="${1:?usage: $0 <subdomain> <apex>}"
APEX="${2:?usage: $0 <subdomain> <apex>}"
UA="${ARTEX_UA:-Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36}"
TS=$(date +%s)
OUT="out_${SUB}_${TS}"
mkdir -p "$OUT"

echo "== [0] 前置：直连检查（必须绕过本机代理）=="
# 走代理时 Host/SNI 会被代理侧改写，看到的是代理/CF 边缘，容易误判
curl -s --noproxy '*' -m 8 -o /dev/null -w 'direct-ok http=%{http_code}\n' "http://${SUB}/" || echo "直连失败：检查代理/防火墙"

echo "== [1] 解析：显式 A 记录 / CNAME / AAAA / 泛解析基线 =="
dig +short A "$SUB"      | tee "$OUT/a.txt"
dig +short CNAME "$SUB"  | tee "$OUT/cname.txt"
dig +short AAAA "$SUB"   | tee "$OUT/aaaa.txt"
# 无泛解析基线：随机名不应有记录（有记录则说明 *.apex 泛解析，A 记录不能作为接管证据）
RND="zz$RANDOM$RANDOM"
for R in "" "1.1.1.1" "8.8.8.8"; do
  if [ -z "$R" ]; then echo -n "sys  $RND: "; dig +short A "${RND}.${APEX}"; 
  else echo -n "@$R $RND: "; dig +short @"$R" A "${RND}.${APEX}"; fi
done | tee "$OUT/wildcard.txt"

IP=$(head -1 "$OUT/a.txt" | tr -d ' \n')
[ -z "$IP" ] && { echo "无 A 记录，本条不适用（走 CNAME 接管路线）"; exit 0; }
echo "目标 IP = $IP"

echo "== [2] 反向解析 PTR：IP 归属是否为本目标/其已知托管商 =="
dig +short -x "$IP" | tee "$OUT/ptr.txt"

echo "== [3] HTTP 基线 + catch-all 对照（关键判据）=="
curl -s --noproxy '*' -m 20 -A "$UA" -D "$OUT/hdr_sub.txt" -o "$OUT/body_sub.bin" "http://${SUB}/"
echo -n "Host=$SUB  "; wc -c < "$OUT/body_sub.bin"; md5sum "$OUT/body_sub.bin" | tee "$OUT/md5_sub.txt"
sleep 2
# 用无关随机 Host 直接打该 IP：若返回字节级相同内容，说明是 catch-all 默认站点，内容不由目标方决定
for H in "totally-random-${TS}.example" "$SUB" "$APEX" "www.${APEX}" "cdn.${APEX}"; do
  curl -s --noproxy '*' -m 20 -A "$UA" -H "Host: $H" -o "$OUT/b_$H.bin" -w "Host=$H code=%{http_code} len=%{size_download}\n" "http://${IP}/"
  md5sum "$OUT/b_$H.bin"
  sleep 2
done | tee "$OUT/catchall.txt"

echo "== [4] TLS 对照：该端点是否仍配置本子域证书 =="
# 期望（未接管）：返回 leaf 证书且 SAN 含本子域
# 期望（已接管）：tlsv1 unrecognized name / 返回他人域名证书
timeout 15 openssl s_client -connect "${IP}:443" -servername "$SUB" </dev/null 2>&1 \
  | grep -Ei 'subject=|issuer=|unrecognized name|verify error|no peer certificate' | tee "$OUT/tls.txt"

echo "== [5] 历史证书：该名是否曾被正常 HTTPS 承载（crt.sh）=="
curl -s --noproxy '*' -m 30 "https://crt.sh/?q=${SUB}&output=json" \
  | tr ',' '\n' | grep -E '"not_before"|"issuer_name"' | tail -20 | tee "$OUT/crt.txt"

echo "== [6] 归属与复用证据：RDAP + passive DNS =="
# 6a PTR 域名注册时间（若为近期注册，几乎可确认是回收 IP 上的停放运营方）
PTRDOM=$(sed 's/\.$//' "$OUT/ptr.txt" | head -1)
if [ -n "$PTRDOM" ]; then
  curl -s --noproxy '*' -m 30 "https://rdap.verisign.com/net/v1/domain/${PTRDOM}" \
    | python3 -c 'import sys,json;d=json.load(sys.stdin);print("PTR-domain:",d.get("ldhName"));print("events:",[e.get("eventAction")+":"+e.get("eventDate","") for e in d.get("events",[])]);print("ns:",[n.get("ldhName") for n in d.get("nameservers",[])])' 2>/dev/null | tee "$OUT/rdap.txt"
fi
# 6b passive DNS：同一 IP 是否被多个互不相关域名共用（IP 已脱离目标方控制的强证据）
curl -s --noproxy '*' -m 30 "https://api.mnemonic.no/pdns/v3/${IP}" \
  | python3 -c 'import sys,json;d=json.load(sys.stdin);[print(r.get("rrtype"),r.get("query"),r.get("times")) for r in d.get("data",[])[:40]]' 2>/dev/null | tee "$OUT/pdns.txt"
# 6c 端口面（可选，判断是否还能承载新页面）
(command -v naabu >/dev/null && naabu -host "$IP" -top-ports 100 -silent) | tee "$OUT/ports.txt"

echo
echo "== 判据清单（四条同时成立 = 成立）=="
cat <<'EOF'
[1] A 记录为显式 IP，且该子域无 CNAME；随机子域在多个解析器均 NXDOMAIN（排除泛解析）
[2] PTR / RDAP 显示 IP 归属无关第三方，且注册时间晚于目标方使用期
[3] catch-all 对照：随机 Host 与真实子域 Host 返回 200 且 md5 完全一致（内容不由目标方决定）
[4] TLS 端点无该子域证书（或下发的是他人域名证书），而 crt.sh 显示该名历史上曾有 LE 签发
[+] passive DNS：同一 IP 还挂着别的垃圾/停放域名（证明 IP 已回收复用）
结论：该子域 Web 内容与证书全由第三方决定 → 可挂任意页面并按 LE HTTP-01 申领受信证书做 HTTPS 仿冒
EOF

echo "证据目录: $OUT"