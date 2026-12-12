# 988Pay/808Pay 系活动抽奖：lottery/coupons 免鉴权 + 配额按 (identifier, 活动) 计

## 1. 前置条件
- 目标站点可达：`https://po.yichuanguandao.com` / `https://p.yichuanguandao.com`（同后端；同系 ps./线路域等效）
- 一个自注册普通会员 `access_token`（登录后从 localStorage / 登录响应取）——**只用于** userinfo 生成 identifier
- 自建 `/svc` v3 信封客户端：
  1. `GET /key/v3/get`（公开、无需凭据）取服务器 P-256 JWK
  2. ECDH → HKDF → AES-256-GCM（请求）+ HMAC-SHA256（签名）
  3. 头：`X-Encrypt-Ver: 3`、`X-Key`、`X-Sign`、`X-Encrypt-Timestamp`、`X-Encrypt-Signature`
  - 现成实现：kb `988pay-988pay.com-系-前端加密-api-逆向-ecdh-hkdf-aes-gcm-hmac-经-s`（id=39499），换 HOST 即可
- 本机有系统代理时必须 `requests Session.trust_env=False` 或 `curl --noproxy '*'`

## 2. 攻击链
```
登录(自注册会员) → activity/list 取 N 个活动 code
      ↓ 每个活动各调一次 userinfo
N 个 identifier（与活动一一对应，每个 totalLotteryCount=1）
      ↓ 拿这 N 个 identifier 反复打同一个转盘
同一转盘抽 N 次、签发 N 张券（lottery 全程不带 Authorization）
      ↓
coupons（匿名）读出券码 → coupon_list（带 token）确认券张数递增
```

## 3. 逐步请求（业务路径以明文表示，实际必须整体塞进 /svc 信封）

### 3.1 取活动列表（需登录）
```
GET /api/v1/mms/front/activity/list
Authorization: Bearer <member token>
→ 200 {"code":0,"data":[{"code":"019c17...","name":"幸运大转盘"}, ... 共 6 个]}
```

### 3.2 每个活动签一个 identifier
```
POST /svc/<b64url(AES-GCM("/support/v1/activity/<活动code>/userinfo"))>
X-Encrypt-Ver: 3 ...
body(明文，加密后):
{"fingerprintId":"01a0448d291a72bd9e619f1830fb9e7d","userToken":"<member token>"}

→ 200 {"code":0,"data":{
    "identifier":"01a1f420dd567ee08ef2c6ec6358b16d",
    "totalLotteryCount":1,
    "remainingLotteryCount":1}}
```
要点：identifier 是 **(用户, 活动)** 维度的产物 → 6 个活动 = 6 个 identifier。

### 3.3 抽奖：匿名，可换 identifier 重复打同一转盘
```
POST /svc/<b64url(AES-GCM("/support/v1/activity/<转盘code>/lottery"))>
# 注意：不带 Authorization / Cookie / userToken
body(明文): {"identifier":"01a1f420eecb78d4808d8242514742e4"}

→ 200 {"code":0,"msg":"","data":{"id":6733,"amount":5,"prizeName":"5B抵用券7","threshold":500}}
```
配额行为：
- 同一 identifier 第二次：
  `500 {"code":70010,"msg":"抽奖次数用完了"}`
- 同一账号换另一个活动签发的 identifier 再打**同一个转盘**：
  `200` 再次出奖，并再签发一张券 → 配额按 identifier 计，未按用户计

### 3.4 匿名读券
```
POST /svc/<b64url(AES-GCM("/support/v1/activity/<活动code>/coupons"))>
body(明文): {"identifier":"01a1f420eecb78d4808d8242514742e4"}

→ 200 {"code":0,"data":[{"code":"<券码>","amount":5,"threshold":500,"issued_at":"2026-11-19 22:12:14"}]}
```
带 token 复核：
```
GET /api/v1/mms/front/activity/coupon_list?status=1
Authorization: Bearer <member token>
→ total 由 2 → 3（每重复抽中一次 +1）
```

## 4. 判据
| 判据 | 期望 | 含义 |
|---|---|---|
| lottery 不带 Authorization | 200 / code=0 / data 有 prizeName+amount | 抽奖接口零鉴权 |
| 同 identifier 重放 | 500 / code=70010 | 幂等 + 配额挂在 identifier 上 |
| 同账号换 identifier 打同一转盘 | 200 再出奖 | 配额维度 = (identifier, 活动)，可被活动数放大 |
| coupons 匿名 | 200 返回券码 | 领券接口零鉴权 |
| coupon_list 带 token | total 递增 | 新券真实落库，非假成功壳 |

### 阴性对照（必做）
```
POST /support/v1/activity/list 或 app_start_up（匿名 / 伪 Bearer） → 401 {"code":10004}
userinfo 只给 uid/accountNo 不给 userToken                            → 70016
账号B token 兑换账号A 的券（exchange）                                → 60002「券已被领取」
匿名 exchange                                                          → 401 10004
```
=> 券在签发时已绑定（status=1），不可跨账号兑换/折现；account/info `balance=0.0`、virtual/assets 988 币 `0.00` 不变。

## 5. 常见失败原因
- 直接 HTTP 打业务路径：必须走 `/svc` v3 信封（`X-Encrypt-Ver: 3`），否则 404/400。
- 把 70010 当成「账号当日封顶」：实际是 identifier 级，换活动 identifier 即重置。
- userinfo 漏 `fingerprintId`（任意 32hex 即可）→ 报错，拿不到 identifier。
- 以为需要 Authorization 才能抽奖：lottery/coupons 匿名即可；而 activity/list、coupon_list、exchange 是另一条鉴权面（401 10004），不要混为一谈。
- 未 `--noproxy '*'` / 未关 trust_env：代理页污染回包，容易把 200 误读成业务成功。

## 6. 影响面 / 定级
- 奖励逻辑滥用：单账号可把每个转盘的抽奖次数放大到「活动数」倍（本例 6 倍），并重复生成抵扣券。
- 券不可跨账号兑换、不可折现、余额与平台币不变 → 未造成直接资金损失，定 **medium**。
- 若券可用于下单抵扣/提现、或活动数量更多、或券可被他人领取，则升级重估。
- 修复建议：lottery/coupons 增加登录态；配额键改为 (userId, 活动) 而非 identifier；identifier 只作游客指纹、不作配额主体；exchange 增加归属校验（现状已有）。