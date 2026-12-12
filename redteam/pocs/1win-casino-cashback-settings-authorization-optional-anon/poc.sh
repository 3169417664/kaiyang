#!/usr/bin/env bash
# POST /api/CASINO_CASHBACK/cashback-settings 匿名可读（authorization:optional 未在服务端落实）
set -u
B=https://1win.com
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
# 若 IPv4 出口被硬封（403 + 13B），改用 IPv6 干净链路：CURL 追加 -6 --resolve "1win.com:443:[2606:4700::6810:85e5]"
CURL=(curl -sS --noproxy '*' -A "$UA" -H 'Content-Type: application/json')

# ① 基线：空 body → 400 Incorrect input data（证明请求已进入后端 DTO 校验，而不是 401/404/SPA 兜底）
"${CURL[@]}" -X POST -d '{}' "$B/api/CASINO_CASHBACK/cashback-settings" -w '\n%{http_code}|%{size_download}\n'
# 期望 400|44B  {"error":{"message":"Incorrect input data"}}

# ② 主判据：只补唯一字段 currency → 200 + 完整返水档位 / VIP 等级
"${CURL[@]}" -X POST -d '{"currency":"USD"}' "$B/api/CASINO_CASHBACK/cashback-settings" -w '\n%{http_code}|%{size_download}\n'
# 期望 200|约1180B：
# {"error":false,"props":{
#   "1":[{"percent":1,"rates":[1215.77,3647.29],"max":36.47,"lpLevelSysName":null},
#        {"percent":2,"rates":[3647.3,6078.82],"max":48.63,...},
#        ... {"percent":30,"rates":[607883.08,12157661527.29],"max":607.88,...}],
#   "2":[{"percent":1,"rates":[800,999.99],"max":1,"lpLevelSysName":"Bronze 1"},
#        {"percent":2,"rates":[1000,1799.99],"max":2,"lpLevelSysName":"Bronze 2"},
#        {"percent":3,"rates":[1800,2299.99],"max":5,"lpLevelSysName":"Bronze 3"},
#        {"percent":4,"rates":[2300,2799.99],"max":7,"lpLevelSysName":"Silver 1"},
#        {"percent":5,"rates":[2800,3749.99],"max":10,"lpLevelSysName":"Silver 2"},
#        {"percent":6,"rates":[3750,5499.99],"max":15,"lpLevelSysName":"Silver 3"},
#        {"percent":7,"rates":[5500,6499.99],"max":40,"lpLevelSysName":"Gold 1"}, ...]}}
# props["1"] = 体育 30 级档位；props["2"] = VIP 8 档（Bronze/Silver/Gold）

# ③ 阴性对照：同前缀标 authorization:required 的端点不应给业务数据
"${CURL[@]}" -X POST -d '{}' "$B/api/CASINO_CASHBACK/cashback-accrue" -w '\n%{http_code}|%{size_download}\n'
"${CURL[@]}" -X POST -d '{"currency":"USD"}' "$B/api/CASINO_CASHBACK/cashback-accrue" -w '\n%{http_code}|%{size_download}\n'
curl -sS --noproxy '*' -A "$UA" "$B/api/CASINO_CASHBACK/cashback-status?currency=USD" -w '\n%{http_code}|%{size_download}\n'
# 期望全部 400|44B（未放行；未见 401，但也没给业务数据 → 不是整前缀无鉴权）

# ④ 静态契约来源（解释字段名与 optional 声明；服务端不可信时靠它推 DTO）
# curl -sS --noproxy '*' "$B/" | grep -oE 'assets/[^"]+\.js' | sort -u     # 首页 121 个 chunk
# 递归抓懒加载闭包（本例 365 个 .js 全部 200）后 grep：
#   grep -l "CASINO_CASHBACK" *.js        # src-BhEV4JZo.js / src-Q-Et4KTm.js
#   grep -l "cashback-settings" *.js      # vue-query-C3N8Sqdu.js
# 原文（变量名保持原样）：
#   Y=`/CASINO_CASHBACK/cashback-settings`, X={authorization:`optional`,tailoring:`none`},
#   Z=async(e,t,n,i)=>(await l.fetch(e,Y,`POST`,{headers:l.headers(),body:{currency:t.currency}},n,i,r)).props
# 对照同文件同族：
#   to={authorization:`required`,tailoring:`mandatory`}  -> /CASINO_CASHBACK/cashback-status
#   Ao={authorization:`required`}                        -> /CASINO_CASHBACK/cashback-accrue
#   bff-C8uMd7Mq.js: headers:()=>({"Content-Type":`application/json`})   # 不带任何鉴权头

# ── 判据 / 证伪 / 影响边界 ───────────────────────────────
# 成立：空 body 400（DTO 层可达）→ 补 currency 200 且 props 出业务真值 → 同前缀 required 端点不给数据
# 证伪：补 {"currency":"USD"} 后仍 400 Incorrect input data，或返回 401/403
# 影响：仅业务配置（返水比例/档位/VIP 映射），响应中无 userId/余额/返水金额 ⇒ medium
# 失败常见原因：--noproxy 缺失 / 需要 -6 走 IPv6 / 漏 Content-Type / currency 取值非法 / 把 SPA 的 200 兜底当成命中