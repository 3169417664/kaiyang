# flexepin pin 出站请求构造面 — 不可武器化（四条向量全否）

## 前提（仍需成立）
`paymethod: ["flexepin","corefy_iframe"]` 数组绕过标量白名单 1000135，进入本地 flexepin 核销 handler；`pin` 未编码拼入出站 URL path（`%00` / `../` / `#` / `?` / NUL 均有差分证据）。

## 已证否的利用向量（别重测）
1. **host 覆盖（9 格）**：`//127.0.0.1:1/`、`http://127.0.0.1:1/`、`https://127.0.0.1:1/`、`\\127.0.0.1:1/`、`@127.0.0.1:1/`、`%2f%2f127.0.0.1:1/`、`https://flex.ego.games/user/get`、`http://nonexist-1345-probe.invalid/`、`//nonexist-1345-probe.invalid/` → **9/9 恒 143B / md5 a0810b2e0d6f 上游 schema 400**。
   - 判据：没有出现本地连接错误（ECONNREFUSED / ENOTFOUND / 超时）也没有自连回显，全部是 Flexepin 上游自有错误体 ⇒ 请求仍打到同一固定 host 的同一 API，pin 只改 path。**不是 SSRF。**
2. **locale 分片凭据差分（8 格）**：`/en-ie`、`/de`、`/it` 三片同回 118B / md5 0a23bd60c4a7「401 Agent Invalid」（同一套失效 agent 凭据）；`/fr`、`/ie`、`/ee`、`/br` 回 75B / md5 b5342f4c31fa「SQLITE_ERROR: no such column: validation」；`/es` 回 83B / md5 f55deda3「no such column: Payment.categories」——后几片在取数层就崩，未到 handler。
3. **编码穿越绕过 CloudFront 路径规则（8 格）**：`..`、`%2e%2e`、`%252e%252e%252f%252e%252e%252f`、`..%252f..%252f..%252f`、`..;/..;/` → 5/5 恒 1062B CloudFront 403「Request blocked」；`%2e%2e/`、`%2f`、`.` → 前置 nginx 429（564B）；`..%2f..%2f..%2f..%2f..%2f` → 1058B CF 400。无任何非 CDN 内容回吐。
4. **独立核销路由（15 候选）**：`/user/wallet/voucher`、`/user/voucher`、`/user/wallet/flexepin`、`/user/flexepin`、`/user/wallet/redeem`、`/user/wallet/pin`、`/user/wallet/deposit/pin`、`/user/wallet/cashout`、`/user/payment/voucher`、`/user/wallet/code`、`/user/coupon`、`/user/wallet/bonus_code`、`/user/voucher/redeem`、`/user/wallet/voucher/redeem`、`/user/wallet/deposit/voucher` → 经 `/system/aggr` 15/15 恒 48B `{"code":404}`；直连两候选回 15B `{"result":null}` catch-all。**券码核销无独立入口。**
5. **SQL 注入（pin 入 SQL）**：`'` / `"` 回落 143B 上游 schema 400（引号未到 SQL 层）；`' OR 1=1--` / `' AND '1'='1` 回 CloudFront 403。pin 不进本地 SQL。

## 资金面
`GET /user/balance` 全轮前后逐字节相同（163B / md5 a2304e4221fca132，全五项 0、withdraw_allowed=0）。每次过金额闸门（20~1000 EUR）的尝试只落一条 `status=error` 永久孤儿流水行（与 finding#1175/#56871 同族：本地 INSERT 先于 PSP 调用）。

## 唯一残余风险
站点侧 Flexepin **agent 凭据失效**（合法 15/16 位 PIN 亦 401 Agent Invalid）。凭据一旦恢复，数组绕过即为「输券码 → 本地直接记账」的上分通道。因此该面的封口条件不是技术不可行，而是运营凭据态；重测时应先投一次合法 16 位 PIN 看是否仍回 401，若回业务错误码（如 4000075 voucher not found）则立即升级为重开利用。