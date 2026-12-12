# a-exchage.com（api 域）零凭据暴露完整 OpenAPI 3.1 规范

## 一句话
`https://api.<换汇品牌域>/openapi.json` 匿名 200，190228 字节，openapi 3.1.0、130 路径 / 138 操作 / 141 schema，
把「开发态登录 + 支付与 KYC 模拟器 + 72 条后台管理接口 + 合作方凭证下载」一次性交底；同站 `/redoc` 仍开放（895B），只有 `/docs` 被关（404）。

## 前置条件
- API 域公网可达，零账号 / 零 Cookie / 零 Authorization / 零 API-Key
- 必须直连：`curl --noproxy '*'`（平台 mitm 代理会改写 content-length 或 TLS 中断 → 假阴性）
- 浏览器 UA（`$ARTEX_UA` 或 Chrome/131）足够，无需 Origin/Referer

## 请求与判据

### 1) 主判据：匿名取规范
```
GET /openapi.json HTTP/1.1
Host: api.<domain>
User-Agent: <UA>
```
```
HTTP/2 200
content-type: application/json
(190228 bytes)

{"openapi":"3.1.0","info":{"title":"A-EXCHANGE API","version":"0.1.0"},"paths":{...}}
```
- 命中三连：HTTP 200 + `application/json` + 六位数字节；`python3 -c "import json;d=json.load(open('openapi.json'));print(d['openapi'],d['info']['title'],len(d['paths']))"`
- 本环境实测：`paths=130`、`operations=138`、`components.schemas=141`、`securitySchemes={MerchantApiKey: http/bearer}`
- 关键统计：138 个操作里**只有 5 个**写了 `security`（全部是 `/api/merchant/v1/*`）；其余 133 个操作没有 security 声明 —— 这只是「规范没写」，不等于匿名可调，必须做第 4 步

### 2) 文档面横向扩散
```
GET /redoc        -> 200 / 895B / <title>A-EXCHANGE API - ReDoc</title>
GET /docs         -> 404 / 22B
GET /api/zzz-nonexistent-probe -> 404 / 22B {"detail":"Not Found"}   # 404 基线
```
判据：`/docs` 关掉不能当作「文档面已收口」，`/openapi.json` 与 `/redoc` 是三条独立入口。

### 3) 规范里最值钱的部分（原文摘录）
| 路径 | 方法 | 说明 |
|---|---|---|
| `/api/auth/dev` | POST | 开发态登录，body `DevAuthIn{telegram_id,first_name,last_name,username}`，description 原文：仅在 `AXE_DEV_AUTH=true` 时存在，生产配置不会带该 flag 启动 |
| `/api/emulator/kyc/{provider_session_id}/outcome` | POST | KYC 模拟器：直接裁定 KYC 结果（`KycEmulatorOutcomeIn{outcome,...}`） |
| `/api/emulator/loveandpay/{invoice_id}/pay` | POST | 支付模拟器：把发票标记为已付（`EmulatorPayIn{amount,payer_name,...}`），可伪造入金 |
| `/api/emulator/loveandpay/{invoice_id}/expire` | POST | 让发票过期 |
| `/api/emulator/refunds/{refund_id}/{invoice_id}` | POST | 退款模拟 |
| `/admin/api/auth/{login,logout,me,reauth,telegram}` | POST/GET | 后台会话 |
| `/admin/api/users`、`/admin/api/users/{user_id}/{block,unblock,rate-multiplier,terms}` | GET/POST | 用户管理与封禁 |
| `/admin/api/withdrawals/{id}/{complete,fail,reject,claim,ton/begin,ton/complete,cardless/issue,chat,chat/messages}` | GET/POST | **提现全流程**（资金下发执行面） |
| `/admin/api/payments/{payment_id}/{approve,refund,payer-declaration/{action}}`、`/admin/api/payments/invoices/{kind}/{invoice_id}/{approve-payer,refund-payer,renew-verification,payer-declaration/{action}}` | POST | 入金放行 / 退款的运营决策面 |
| `/admin/api/checkout-reviews`、`/{public_id}/{decision,reveal,passport-photo}` | GET/POST | 结算审核与**客户护照影像** |
| `/admin/api/partners/{partner_id}/{approve,reject,terms,doverkapay,api-kyc,terminal-kyc,payer-submissions}` | POST/GET | 合作方准入与 KYC |
| `/admin/api/reserves`、`/admin/api/settings`、`/admin/api/settings/{key}` | GET/POST | 储备金与系统设置 |
| `/admin/api/audit`、`/admin/api/reports/{analytics,financial}`、`/admin/api/business-overview` | GET | 审计与财务报表 |
| `/api/merchant/v1/{account,invoices,invoices/{invoice_id}}` | GET/POST/DELETE | 商户 API（唯一声明 `MerchantApiKey` bearer 的一组） |
| `/api/partner/documents/{filename}`、`/api/partner/documents/{filename}/link` | GET | 合作方凭证文件下载，filename `minLength=1,maxLength=64`，`authorization` 头可选 |

业务侧同时暴露在另一个端点：`https://api.<domain>/` 首页 HTML 引用的前端 bundle 里可读到 `api_config.json`（demo/preview 标记、botUsername、汇率、三档线下网点 atm/courier/office、minRub=100、maxRub=1000000），可与规范交叉确认「这是生产还是 preview 实例」。

### 4) 落地校准：区分「蓝图泄露」与「未授权数据面」（必做）
```
GET /admin/api/users          -> 401 {"error":{"code":"session_missing","message":"Войдите в админку.","details":{}}} (95B)
GET /admin/api/auth/me        -> 401 session_missing
GET /admin/api/reserves       -> 401 session_missing
GET /api/merchant/v1/account  -> 401 {"code":"invalid_api_key"} (92B)
GET /api/partner/documents/x.pdf -> 401 {"code":"token_missing"} (95B)
```
结论：**数据面鉴权门完整收口**，本条不是未授权读写，而是「一份完整的作战地图 + 参数契约」。定级 high 的理由：它把「找接口」这一步完全抹掉，直接给出 72 条后台写接口、模拟器状态机与凭证下载路径。

### 5) 生命周期校准：规范里的端点到底活不活（用不存在的 id 打，零副作用）
```
POST /api/auth/dev                                  -> 403 {"error":{"code":"dev_auth_disabled","message":"Вход без Telegram отключён."}} (106B)
POST /api/emulator/kyc/nonexistent-probe/outcome     -> 410 {"code":"verification_on_payment_page"} (150B)
POST /api/emulator/loveandpay/nonexistent-probe/pay  -> 422 {"code":"validation_error","details":{"fields":[{"field":"amount",...}]}} (200B)
POST /api/emulator/loveandpay/nonexistent-probe/expire -> 404 not_found (93B)
POST /api/emulator/refunds/nope/nope                -> 404 not_found
POST /api/auth/refresh                              -> 401 token_missing
POST /api/auth/telegram                             -> 422 validation_error（缺 init_data）
```
解读（这条是复用时最省时间的一段）：
- `/api/auth/dev` **存在但被开关关闭**（403 dev_auth_disabled）→ 不要在这里做口令/参数爆破，除非有证据该实例的 `AXE_DEV_AUTH=true`
- `/api/emulator/*` **在生产是活的**：`kyc/outcome` 回 410「验证在支付页进行」、`loveandpay/pay` 回 422 参数校验（而不是 404）→ 拿到真实 `invoice_id` / `provider_session_id` 后即可驱动支付与 KYC 状态机，优先级高于后台口令面
- 404 基线是 `{"detail":"Not Found"}/22B`；93B/`not_found` 是应用层自己的 404（说明路由匹配上了、业务判空）

## 常见失败原因
1. 走代理：得到 000/502，或 body 被改写/截断 → 必须 `--noproxy '*'`，并把 size 与 md5 记下来做二次比对
2. 只打 `/docs`：FastAPI 关 `/docs` 很常见，但 `/openapi.json`、`/redoc` 往往还在，三条都打
3. 把「规范里出现 `/admin/api/*`」写成「后台未授权」：假阳性，必须逐条打一次拿 401 基线（本条第 4 步）
4. 只数 `len(paths)`：同路径多 method 会低估攻击面（130 paths vs 138 ops）
5. 拿不存在 id 打模拟器时把 410/422 当成「接口不存在」：410/422 反而证明路由活着，只有 404 `{"detail":"Not Found"}` 才是真没有

## 后续利用顺序（同类换汇/支付站通用）
1. `/api/emulator/*` 找活体 id（自建单/分享链接/客服记录）→ 伪造入金或跳过 KYC
2. 后台弱凭据面：`/admin/api/auth/login`（只做弱凭据验证，≤50 次/入口）
3. `/api/partner/documents/{filename}`：filename 限 64 字符，试 `link` 分支的 token 语义
4. 从 `/admin/api/settings/{key}` 与 `/admin/api/reserves` 的 schema 逆推配置项名，找未声明的读写面