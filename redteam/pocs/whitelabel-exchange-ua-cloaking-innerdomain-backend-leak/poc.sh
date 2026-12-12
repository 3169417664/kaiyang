#!/usr/bin/env bash
# 白标交易所站群 UA 定向 cloaking → 泄露运营方自有后端域
# 前置：零账号；串行 ≥3s；只读 GET；对登记到的自有域只做 DNS 解析，不发 HTTP
set -u
D="${D:-www.example-exchange.tld}"          # 站群域名（可多个 TLD）
UA_DESK='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
UA_G='Mozilla/5.0 (compatible; Googlebot/2.1; +http://www.google.com/bot.html)'
UA_B='Mozilla/5.0 (compatible; Baiduspider/2.0; +http://www.baidu.com/search/spider.html)'
UA_WX='Mozilla/5.0 (iPhone; CPU iPhone OS 17_5_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148 MicroMessenger/8.0.49(0x18003130) NetType/WIFI Language/zh_CN'
C="curl -sS -k --noproxy '*' -m 25"

# ---------- 0) 挑战页判据（每次必查，命中即样本作废） ----------
chk(){ # $1=file
  if grep -qE 'alicfw_gfver|parm_0|onload="check\(\)"' "$1" 2>/dev/null; then
    echo "!! $1 是反爬挑战页（$(wc -c <"$1")B），本次作废，换出口/延后重试"; return 1; fi
  wc -c <"$1" | xargs echo "ok size:"; }

# ---------- 1) A/B：同 IP、同语言，只换 UA ----------
$C -A "$UA_DESK" -H 'Accept-Language: zh-CN,zh;q=0.9' -H 'Accept: text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8' \
   "https://$D/" -o a.html -w 'A %{http_code} final=%{url_effective}\n'; chk a.html
sleep 3
$C -A "$UA_G"    -H 'Accept-Language: zh-CN,zh;q=0.9' -H 'Accept: text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8' \
   "https://$D/" -o b.html -w 'B %{http_code} final=%{url_effective}\n'; chk b.html

for f in a.html b.html; do
  echo "--- $f"
  grep -oE '"(ipRegion|market|locale|innerDomain|cdnBaseUrl)":"[^"]*"' "$f" | sort -u
done
# 判据：ipRegion / market / locale 三项完全一致，仅 innerDomain 变化
#       本次：A → innerDomain=https://www.okx.com（83554B，落 /zh-hans-eu）
#             B → innerDomain=https://www.ouchyi.support（91560B，落 /zh-hans）
#       ⇒ 服务端按 UA 定向分流并泄露运营方自有后端域

# ---------- 2) 第二次独立复现（换 UA 字符串，换/不换 TLD） ----------
sleep 3
$C -A "$UA_B" -H 'Accept-Language: zh-CN,zh;q=0.9' "https://$D/" -o c.html -w 'C %{http_code}\n'; chk c.html
grep -oE '"innerDomain":"[^"]*"' c.html
sleep 3
$C -A "$UA_WX" -H 'Accept-Language: zh-CN,zh;q=0.9' "https://www.<另一TLD>/" -o d.html -w 'D %{http_code}\n'; chk d.html
grep -oE '"(ipRegion|locale|innerDomain|cdnBaseUrl)":"[^"]*"' d.html | sort -u

# ---------- 3) 变量解耦（不做这一步会把语言/IP 误当主因） ----------
# a) 同一微信 UA，换英文
sleep 3
$C -A "$UA_WX" -H 'Accept-Language: en-US,en;q=0.9' "https://$D/" -o e.html -w 'E %{http_code}\n'; chk e.html
grep -oE '"(locale|innerDomain)":"[^"]*"' e.html | sort -u     # 期望回落官方镜像域
# b) 换出口 IP、语言保持中文（走不同出口/代理节点）
#    → 若仍为官方域，说明 IP 不是决定项
# c) 桌面 UA + 中文（本次有命中自有域的记录）→ 说明触发条件不是"仅爬虫 UA"，
#    而是 UA 类别 × 中文 locale 的组合，且可能非确定 ⇒ 判定需多次复现

# ---------- 4) 自有基础设施硬编码（独立泄露面，正常访客版本同样存在） ----------
sleep 3
$C -A "$UA_DESK" -H 'Accept-Language: zh-CN,zh;q=0.9' "https://www.<另一TLD>/" -o f.html -w 'F %{http_code}\n'; chk f.html
grep -oE '"cdnBackupList":\[[^]]*\]' ./*.html | sort -u
# 本次 5/6 份 = ["https://static.<自有CDN域>"]；仅微信版多一项官方域
# 判据：第三方域出现在"自有 CDN 备份列表"里 ⇒ 运营方自有基础设施（不是官方资产）

# ---------- 5) DNS 归因（只解析，不发 HTTP 请求） ----------
dig +short "www.<自有后端域>"; dig +short "<自有后端域>"
# 本次：www 侧 CNAME 到与站群同一条 DDoS 回源；apex 与站群 apex 同一入口 IP
#       ⇒ 反证该域属同一运营方

# ---------- 判据汇总 ----------
# 成立（三条同时）：
#  1 同 IP / 同 Accept-Language，仅 UA 不同 → innerDomain 在官方镜像域与运营方自有域之间切换；
#  2 至少两组不同 UA + 跨一个 TLD 复现同一切换；
#  3 变量解耦显示仅换 IP 不触发、换回英文回落。
# 影响：普通访客只见镜像页，真实业务后端被藏在服务端判定之后 → 泄露业务承载域、可做站群归属聚类；
#       反向也说明对搜索引擎爬虫投喂的是自有页面而非镜像页（cloaking）。
# 失败/误判原因：
#  - 没先排除挑战页 → 拿到的全是同一张挑战页，grep 不到配置字段；
#  - 只换 UA 不控语言/出口 → 无法排除语言或 IP 单独作用；
#  - 单发命中就下结论 → 该族分流存在非确定性，需多次 A/B；
#  - 对 out-of-scope 自有域直接发 HTTP 请求 → 越界；只做解析与登记。