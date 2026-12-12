#!/usr/bin/env bash
# 管理端 SPA bundle 零凭据泄露后台 RPC 接口面（实例：交易所 adminka 管理端）
# 前置：目标可达；零账号 / 零 Cookie / 零 token；curl -sk --noproxy '*' 直连；串行 2–3s；只读 GET
set -u
H="${H:-https://i.foxchange.ch}"
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
C="curl -sS -k --noproxy '*' -A $UA"
W=/tmp/adminka; mkdir -p $W; cd $W

# ---------- 1) 壳页：确认管理端入口并现取 bundle 名 ----------
$C "$H/adminka" -o adminka.html -w 'shell %{http_code} %{size_download}B\n'
head -c 400 adminka.html; echo
# 判据：200 / 637B 级；title=Exchange admin console；
#       正文引用 /assets/config.js 与 /adminka/assets/index-<hash>.js

# ---------- 2) 入口 bundle：确认 RPC 单入口与鉴权方式 ----------
B=$(grep -oE '/adminka/assets/index-[A-Za-z0-9_-]+\.js' adminka.html | head -1)
$C "$H$B" -o entry.js -w "entry %{http_code} %{size_download}B\n"
grep -oE 'post\("/adminka/api"[^)]{0,140}' entry.js
# 命中：Ie.post("/adminka/api",{jsonrpc:"2.0",method:o,params:n,id:Date.now()},{headers:{"Content-Type":"application/json"}})
# 关键：请求头里没有 Authorization —— 鉴权只依赖服务端下发 sid cookie；所有管理动作共用这一个 JSON-RPC 入口

# 附带的 REST 侧线索（同一 bundle 内）
grep -oE 'create\(\{baseURL:"[^"]*"[^)]{0,160}' entry.js
grep -oE 'get\("/user/current"\)' entry.js

# ---------- 3) 全量 bundle：管理方法清单 + 登录 / 上传契约 ----------
for j in $(grep -oE '/adminka/assets/[A-Za-z0-9_.-]+\.js' adminka.html | sort -u); do
  n=$(basename "$j"); $C "$H$j" -o "$n" -w "$n %{http_code} %{size_download}B\n"
done

# 32 条 RPC 方法（本次实测清单，业务语义类名而非框架名）
grep -ohE '"[a-z][a-zA-Z0-9_-]*\.[A-Z][A-Za-z0-9_]*"' ./*.js | sort -u
# users.GetUsers / GetUser / ChangeIsAdmin / SetKycLevel / SetEmailVerification
# configs.GetConfigs / UpdateConfig
# sell.GetSells / ProcessSell / RejectSell / AssignPaymentId / CAddMethod / CUpdateMethod
# buy.* / fees.GetFees / balances.* / transactions.GetTransactions
# hm.GetOperationsList / hm.GetAddressBalances / hm.BalancesOverview   ← 热钱包面
# settings-personalization.GetAllSettings / UpdateSetting / common.HasProductAccess
# upload.UploadFile

grep -oE 'post\("/auth/signIn"[^)]{0,80}' ./*.js        # 登录契约 {email,password}
grep -oE '"upload\.UploadFile"[^]]{0,120}' ./*.js       # [{name:<fileName>,data:<base64>}]
grep -oE '\["image/[^]]*\]' ./*.js                      # 白名单，本次含 image/svg+xml（主动内容）

# 页面路由（前端路由表），本次 9 条：
grep -ohE '"/(auth|users|fiat|theme|buy-methods|sell-methods|config|fees|hashmaker)[a-zA-Z/-]*"' ./*.js | sort -u

# ---------- 4) 边界核对（避免把假象写成结论） ----------
# a) 无 sourceMap：应无输出
grep -ohE 'sourceMappingURL=[^[:space:]]*' ./*.js
$C "$H/adminka/assets/index-RsmlN8Uv.js.map" -o map.bin -w 'map %{http_code} %{size_download}B\n'
sha256sum map.bin adminka.html    # 两者同 sha（637B SPA 壳）= SPA 回落，非源码泄露
$C "$H/adminka/assets/zzz-8f3a.js" -o zzz.bin -w 'zzz %{http_code} %{size_download}B\n'
sha256sum zzz.bin adminka.html    # 同 sha ⇒ 无目录列举

# b) 备份假象（nginx location 前缀匹配）：
$C "$H/assets/config.js"     -o c1.js -w 'c1 %{http_code} %{size_download}B\n'
$C "$H/assets/config.js.bak" -o c2.js -w 'c2 %{http_code} %{size_download}B\n'
$C "$H/assets/config.jsXYZ-8f3a" -o c3.js -w 'c3 %{http_code} %{size_download}B\n'
sha256sum c1.js c2.js c3.js    # 三者相同 ⇒ 前缀匹配吐出同一文件，不是"备份泄露"

# c) 网关前缀拦截 vs 业务鉴权（区分方法级 403 与路径级 403）
for p in /adminka/api /adminka/apix /adminka/apiX /api/user/current /api/users; do
  $C -X POST -H 'Content-Type: application/json' -d '{}' "$H$p" -o r.bin \
     -w "$p %{http_code} %{size_download}B\n"; head -c 120 r.bin; echo
done
# 本次：/adminka/api* 一律 107B {"code":403,...}（前缀级）；
#       /api/user/current 401、/api/users 404 Route not found（真实业务面语义）

# ---------- 判据汇总 ----------
# 成立（三条同时）：
#  A 壳页 200 且标题/资源路径表明是运营管理端；
#  B 入口 bundle 匿名 200，含 JSON-RPC 单入口且不带 Authorization；
#  C 全量 bundle 离线可提取 30+ 条 <namespace>.<PascalCase> 业务方法 + 登录/上传入参契约。
# 不成立 / 别夸大：
#  - .map 或目录返回 SPA 壳 ⇒ 只有接口契约，没有源码；
#  - 无 sourceMappingURL ⇒ 不能声称 sourcemap 泄露；
#  - 管理 API 匿名 403 是网关前缀拦截，不能当成"已绕过鉴权"。
# 常见失败原因：
#  - 构建更新导致 bundle 哈希变化 → 必须从壳页现取；
#  - 只下载入口 bundle 会漏掉大部分方法（本次 32 条清单在 659481B 那份里，入口只有 390855B）；
#  - 走本机/平台代理 body 被改写或 TLS 断 → 用 --noproxy '*'。