# ============================================================
# 匿名读内部运营标签全表（服务端不过滤、前端筛选）判定链路
# 靶标形态：平台类自研 JSON API（本例 Rails 风格，响应头带 x-runtime；前端 Nuxt/Vue chunk 调用 /info/statuses）
# 前置：零凭据（无账号 / 无 Cookie / 无 Authorization），能访问 api 子域与主站前端
# ============================================================

H='https://api.<主域>'
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'

# ---------- 1) 主判据：匿名读整表 ----------
curl -sS -D hdr.txt -o statuses.json -w 'HTTP=%{http_code} SIZE=%{size_download}\n' \
  "$H/api/info/statuses" \
  -H 'Accept: */*' \
  -H "Referer: https://www.<主域>/" \
  -A "$UA"
# 成立：HTTP 200 + JSON 数组（本例 108 条 / 8691B / x-runtime 0.02）

# ---------- 2) 量化「越界」：总数 vs 前端可见数 ----------
python3 - <<'EOF'
import json
d = json.load(open('statuses.json'))
print('count', len(d),
      'status_true', sum(1 for x in d if x.get('status')),
      'writable_true', [x.get('id') for x in d if x.get('writable')],
      'with_conditions', sum(1 for x in d if x.get('conditions')))
print('internal_names:', [x['name'] for x in d if not x.get('status')])
EOF
# 判据：count 远大于前端可见数（本例 108 vs 8），且 status=false 的名称里出现
#   BA/Abuser Tags、Test users CRM、CRM TEST、PSP TEST、<国别> Utorg、Rapid Transfer & PSCD <国别>、
#   3+ Deposits for Card Acq、WP Affiliates - <N> Aff IDs、Affected players after <日期>、India Only …
# —— 这类内部风控 / CRM / PSP 合作方 / 运营分群标签不应下发给匿名访客

# ---------- 3) 前端对照（证明是服务端越界，不是前端本该展示） ----------
curl -sS -A "$UA" 'https://www.<主域>/' -o index.html
# 从 <script src> / <link rel=modulepreload> 枚举 chunk 后逐个 grep：
#   grep -o '.\{0,80\}/info/statuses.\{0,200\}' chunk.js
# 典型命中：
#   async function Ve(){return de("/info/statuses",{method:"GET"})}
#   ye("vip-info-statuses",()=>Ve().catch(()=>[]),{default:()=>[],server:!1})
#   const g=x.value??[]; ... (ke(l)??[]).filter(o=>!!o)     // 客户端只保留 status===true
# ⇒ 全部条目由服务端下发，筛选在浏览器里做 ⇒ status=false 的条目属越界下发

# ---------- 4) 边界与阴性对照（别夸大） ----------
# 4.1 字段面：仅 name / conditions / status / id / writable —— 不含玩家余额、订单、资金、联系方式
# 4.2 写面：writable 全 false、conditions 全为空数组 ⇒ 不构成标签改写面
# 4.3 同前缀其它端点对照：只有本路径全量下发才归到本条；其它 /api/info/* 若同样匿名 200 需单列
# 4.4 身份对照：带一个普通玩家 Cookie 再发一次，响应应与匿名逐字节一致（证明不是"登录后才有"）

# ---------- 失败时的常见原因 ----------
# - 401/403：规则已收口，或该端点已迁到需要会话；换 /api/v1/... 及前端 chunk 里重新 grep 路径
# - 404/HTML：路径变更或前端已换构建；从首页 chunk 里搜 'info/statuses' / 'statuses' 重新取契约
# - 200 但条数=前端可见数：服务端已加过滤，本条不成立
# - 000/TLS EOF：出口被拦，换 --noproxy '*' 直连或换出口复测