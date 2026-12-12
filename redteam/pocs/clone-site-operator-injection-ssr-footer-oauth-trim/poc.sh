#!/usr/bin/env bash
# 克隆/镜像站「运营方注入」判定：与官方同路径逐项 diff（全程只读 GET）
# 用法: MIRROR=https://www.ouyigw.kim OFFICIAL=https://www.okx.com bash clone_operator_injection.sh
# 铁律: 同一出口 IP、同一 UA/Accept-Language/Accept，只换域名；串行 ≥2s
set -u
MIRROR="${MIRROR:-https://www.ouyigw.kim}"
OFFICIAL="${OFFICIAL:-https://www.okx.com}"
P="${P:-/en-eu}"
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
C=(curl -sk --noproxy '*' --max-time 20 -A "$UA" -H 'Accept-Language: en-US,en;q=0.9' -H 'Accept: text/html,application/xhtml+xml')

echo '=== [0] 抓基线（同 UA / 同 locale / 同路径）==='
"${C[@]}" "$MIRROR$P"                -o m_home.html  -w 'mirror   %{http_code} %{size_download}B\n'; sleep 2
"${C[@]}" "$OFFICIAL$P"              -o o_home.html  -w 'official %{http_code} %{size_download}B\n'; sleep 2
"${C[@]}" "$MIRROR$P/account/login"  -o m_login.html -w 'mirror-login   %{http_code} %{size_download}B\n'; sleep 2
"${C[@]}" "$OFFICIAL$P/account/login"-o o_login.html -w 'official-login %{http_code} %{size_download}B\n'
# 作废判据: 响应 ~8233B 且含 alicfw_gfver / parm_0 / onload="check()" → 阿里云挑战页，重试或换出口

echo '=== [1] 页脚 Web3 入口（运营方注入的主判据）==='
grep -oE '<a href="[^"]+"[^>]*aria-label="Web3"' m_home.html
grep -oE '<a href="[^"]+"[^>]*aria-label="Web3"' o_home.html
# 期望: 官方 https://web3.okx.com/ ；镜像 运营方自有域（本例 https://web3.zhgwexpouy.net/）
#       同站其他页面可能指向第二个运营方域（本例 https://web3.ouyigw.kim/）→ 模板级替换、分批次不一致

echo '=== [2] 登录页三方 OAuth 渲染统计 ==='
for f in m_login.html o_login.html; do
  printf '%-16s ' "$f"
  for a in Google Apple Telegram Wallet; do printf '%s=%s ' "$a" "$(grep -oc "alt=\"$a\"" "$f" || true)"; done
  printf 'google-client-button=%s\n' "$(grep -oc 'google-client-button' "$f" || true)"
done
# 期望: 官方 1/1/1/1 + gsi=1 ；镜像 0/0/0 + Wallet=1 + gsi=0

echo '=== [3] SSR props 仍声明全部登录方式（证明是渲染裁剪，不是站点本来没有）==='
grep -oh '"availableSocialTypes":\[[^]]*\]' m_login.html o_login.html
# 期望两站均为 ["GOOGLE","APPLE","TELEGRAM","WALLET"]

echo '=== [4] 前端 bundle 比对（列表一致 ⇒ 差异全在服务端渲染层）==='
grep -ohE 'https://[^"]+\.js' m_home.html | sed 's#.*/##' | sort -u > m_js.txt
grep -ohE 'https://[^"]+\.js' o_home.html | sed 's#.*/##' | sort -u > o_js.txt
if diff -q m_js.txt o_js.txt >/dev/null; then
  echo "JS bundle 文件名列表一致（本实例 16 个同名同哈希，diff 无输出）"
else
  echo 'JS bundle 有差异：必须逐文件 sha256 后再下结论（可能前端也被改）'
  diff m_js.txt o_js.txt || true
fi

echo '=== [5] 注入目标的落点（是否独立基础设施）==='
getent hosts web3.zhgwexpouy.net zhgwexpouy.net web3.ouyigw.kim www.ouyigw.kim 2>/dev/null \
  || printf 'zhgwexpouy.net\nweb3.zhgwexpouy.net\nweb3.ouyigw.kim\nwww.ouyigw.kim\n' | dnsx -silent -a -resp
# 本实例: web3.zhgwexpouy.net → 43.159.94.82 ; zhgwexpouy.net → 47.242.161.22 （与主站分离）
#         web3.ouyigw.kim → 170.33.96.18 ; www.ouyigw.kim → 170.33.96.18（阿里云高防 CNAME）
# 证书: CN=*.ouyigw.kim, issuer=Aliyun RSA TLS DV G1（DV，非官方证书）

echo '=== [6] 证伪矩阵（缺这步就会滥报）==='
# 1) 收款地址替换：对两站 HTML/JS 跑 BTC/ETH/TRX 地址正则，逐条对比
#    本实例结果：BTC 3VYXZL138nTuudLxLVfVCmHrcXY 一致、136 个 ETH 合约地址一致、6 个 TRX 地址一致
#    → 收款地址替换 证伪
# 2) 邀请码注入：grep inviteCode|affiliate|refCode|referral|promoCode
#    本实例结果：两站均 0 命中 → 邀请码注入 证伪
# 3) 凭据外发：登录提交逻辑在 okxLogin 的依赖 chunk 内，本次未逐拉比对
#    → 「登录凭据外发到非 okx.com 域名」不下结论