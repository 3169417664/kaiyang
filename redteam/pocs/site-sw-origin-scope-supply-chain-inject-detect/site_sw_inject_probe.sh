#!/usr/bin/env bash
# 站点失陷检测：外部恶意脚本 + origin 级 Service Worker 注入
# 用法: bash site_sw_inject_probe.sh https://p2pb2b.com/blog/
# 以及: bash site_sw_inject_probe.sh https://p2pb2b.com/blog/ <SW_URL> <EXTERNAL_HOST>
set -u
PAGE="${1:?usage: $0 <page-url> [sw-url] [external-host]}"
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
C=(curl -sS --noproxy '*' -A "$UA")
D="$(mktemp -d)"; cd "$D" || exit 1
echo "[*] workdir $D"

######################## 1) 抓页面：外部脚本 / SRI / SW 注册点 ########################
"${C[@]}" -m 30 "$PAGE" -o body.html -D page.hdr
echo "[1] $PAGE -> $(head -1 page.hdr | tr -d '\r')"

echo "--- 外部脚本（src 为 http(s) 外域）---"
grep -oE '<script[^>]+src="https?://[^"]+"' body.html \
  | sed -E 's/.*src="([^"]+)".*/\1/' | sort -u

echo "--- SRI 统计（0 = 全站第三方脚本无 integrity）---"
echo "integrity=<no-attr>  出现次数: $(grep -c '<script' body.html) 个 script / $(grep -o 'integrity=' body.html | wc -l) 个 integrity"
grep -oE '<script[^>]*src="https?://[^"]+"[^>]*>' body.html | head -20

echo "--- Service Worker 注册点 ---"
grep -oE "serviceWorker\.register\([^)]{0,160}" body.html
grep -oE "scope\s*:\s*'[^']*'" body.html
echo "--- 注入标记注释（形如 <!--i37576-->，常与被投文件同前缀）---"
grep -oE '<!--[A-Za-z0-9]{4,16}-->' body.html | sort -u

echo
echo "[!] 缺失项自查：页面是否只有部分路径被注入？务必再抓 4 篇详情页与首页做阴性对照。"

######################## 2) 第三方域可控性：RDAP + DNS + TLS + 取脚本 ########################
D2="${3:-appleintra.com}"
JSURL="${4:-https://www.$D2/js/jquery-3.7.11.slim.min.js}"
echo "[2] 第三方域可控性: $D2"
if curl -sS --noproxy '*' -m 20 "https://rdap.verisign.com/com/v1/domain/$D2" -o rdap.json && [ -s rdap.json ]; then
  python3 - <<'PY'
import json
j=json.load(open('rdap.json'))
ev={e.get('eventAction'):e.get('eventDate') for e in j.get('events',[])}
print('events  :',ev)
print('ns      :',[n.get('ldhName') for n in j.get('nameservers',[])])
print('status  :',j.get('status'))
for ent in j.get('entities',[]):
    if 'registrar' in ent.get('roles',[]):
        for v in ent.get('vcardArray',[[],[]])[1]:
            if v[0]=='fn': print('registrar:',v[3])
PY
else
  echo "  RDAP(verisign) 失败，兜底 rdap.org"; curl -sS --noproxy '*' -m 20 "https://rdap.org/domain/$D2" | head -c 400; echo
fi
echo "  A    : $(dig +short A $D2 | tr '\n' ' ')"
echo "  AAAA : $(dig +short AAAA $D2 | tr '\n' ' ')"
echo "  MX   : $(dig +short MX $D2 | tr '\n' ' ')"
echo "  TXT  : $(dig +short TXT $D2 | tr '\n' ' ')"
echo "  www  : $(dig +short A www.$D2 | tr '\n' ' ')"
echo | openssl s_client -connect "www.$D2:443" -servername "www.$D2" 2>/dev/null \
  | openssl x509 -noout -subject -dates 2>/dev/null | sed 's/^/  tls: /'
"${C[@]}" -m 20 -o /dev/null -w '  root: %{http_code} %{size_download}B\n' "https://www.$D2/" || true
"${C[@]}" -m 20 -o js.bin -D js.hdr -w '  js  : %{http_code} %{size_download}B\n' "$JSURL" || true
echo "  js 头: $(head -1 js.hdr | tr -d '\r')  cors=$(grep -i '^access-control-allow-origin' js.hdr | tr -d '\r')"
echo "  -> 判据：注册日极新 + registrar 廉价/自助 + NS=CF + apex 无 A/MX/TXT + 版本号伪造官方 = 投放壳域"
echo "  -> 脚本请求 204 且 size=0 才是 cloaking（404 说明没这文件）；改 UA/Referer 各再试一次"

######################## 3) SW 文件：授权范围 + 在线开关 + 行为 ########################
SW="${2:-}"
if [ -z "$SW" ]; then
  # 从页面里自动提取 register 的第一个参数
  SWREL=$(grep -oE "serviceWorker\.register\('[^']+'" body.html | head -1 | sed -E "s/.*'(.*)'/\1/")
  [ -n "$SWREL" ] && SW="$SWREL"
  case "$SW" in /*) SW="$(printf '%s' "$PAGE" | cut -d/ -f1-3)$SW";; esac
fi
echo
echo "[3] Service Worker: ${SW:-<未发现>}"
if [ -n "$SW" ]; then
  "${C[@]}" -m 25 -D sw.hdr "$SW" -o sw.js
  head -1 sw.hdr | tr -d '\r' | sed 's/^/  /'
  echo "  content-type          : $(grep -i '^content-type' sw.hdr | tr -d '\r')"
  echo "  service-worker-allowed: $(grep -i '^service-worker-allowed' sw.hdr | tr -d '\r')   <-- 有 / 才是全 origin 授权"
  echo "  x-sw-on               : $(grep -i '^x-sw-on' sw.hdr | tr -d '\r')"
  echo "  size                  : $(wc -c < sw.js)B"
  echo "  --- 行为特征 ---"
  grep -nE "TOKEN|BEACON|serviceWorker|addEventListener\('fetch'|/v2/|credentials\s*:\s*'include'|@" sw.js | head -30
  echo "  --- ping 在线开关 ---"
  "${C[@]}" -m 15 -D - -o /dev/null "$SW?ping=1" | grep -iE '^HTTP/|^x-sw-on' | tr -d '\r' | sed 's/^/  /'
fi

######################## 4) beacon 收集端点存活 ########################
BEACON=$(grep -oE "const\s+BEACON\s*=\s*'[^']+'" sw.js 2>/dev/null | sed -E "s/.*'(.*)'/\1/")
if [ -n "${BEACON:-}" ]; then
  case "$BEACON" in /*) BU="$(printf '%s' "$PAGE" | cut -d/ -f1-3)$BEACON";; *) BU="$BEACON";; esac
  echo
  echo "[4] beacon: $BU"
  "${C[@]}" -m 15 -o /dev/null -w '  %{http_code} %{size_download}B\n' "$BU"
  echo "  -> 204 且 size=0 = 端点存在且匿名可达（无鉴权）；404/403 = 已清理"
fi

echo
echo "[*] 产物目录 $D （body.html / page.hdr / rdap.json / js.hdr / sw.hdr / sw.js）"
echo "[*] 只读采集完成。不要对 beacon 以外的接口做写操作，不要注册/卸载对方 SW。"

# ==============================================================================
# 判据汇总（四条齐 → 站点失陷，供应链级 origin 控制）
#   ① HTML 引用未受控域脚本，无 integrity/crossorigin，且该域不属目标品牌
#   ② 该域 RDAP 注册日极新、apex 无 A/AAAA/MX/TXT、registrar 廉价、NS 集中 CF、
#      脚本名伪造官方版本（本例 jquery-3.7.11，官方为 3.7.1）
#   ③ 该脚本请求返回 204 空体（cloaking，暂不投递；随时可换成任意 JS）
#   ④ SW 200 + content-type application/javascript + service-worker-allowed: /
#      + 正文含 BEACON/TOKEN 与 fetch 劫持同源 /v2/* 的逻辑（+ ?ping=1 仍在线）
#
# 影响面（报告用）：
#   scope:'/' 的 SW 在用户访问被注入页面后即装入，此后所有同源请求
#   （/v2/user/info、/v2/settings/general、下单/提现）均可被拦截改写并回带 cookie。
#   SW 注册不随 cookie/登出清除，只能靠 SW 文件长期 404 或用户手动清站点数据。
#   攻击者保留该文件即可随时换逻辑，无需再改站点。
#
# 常见假阴性：
#   - 走代理：响应头丢失、TLS 挂起、204/200 混淆 → 一律 --noproxy '*'
#   - 只抓首页：载荷只注入在 /blog/ 及文章页（本例首页与 /settings 干净）
#   - 只 grep serviceWorker：载荷可能被拼接/混淆；用 <!--marker--> 注释反查 <marker>.php
#   - 把 204 当"不存在"：必须看 size=0 且非 404；换 UA/Referer 复测
#   - RDAP 限流：用 https://rdap.org/domain/<d> bootstrap 兜底
# ==============================================================================