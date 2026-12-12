# EB 类钱包 H5 提现接口 isMicroPayment 客户端布尔绕过二次安全校验项

## 1. 结论

`POST /eb-web-api/dw/withdraw/usdt/v1/u/withdraw` 在决定「是否需要二次安全校验项」时，
采信客户端请求体里的布尔字段 `isMicroPayment`。

同一账号、同一会话、其余参数逐字相同：

| 组 | isMicroPayment | 响应（解密后） |
|---|---|---|
| A（基线） | false | `{"code":4002,"msg":"传入的参数有误"}` |
| B（仅改这一个字段） | true | `{"code":51083,"msg":"尊敬的用户，您好！请先完成实名认证，创建您的专属钱包"}` |

4002 是参数/二次校验项层的拒绝；它消失且请求推进到 51083（KYC/专属钱包）业务层，
说明服务端把「是否校验 list/securityValicationType」的判断交给了客户端上传的标志。

影响面：对**已实名**账户，该分支等价于免除资金密码 / 谷歌二次校验等资金安全校验项；
本次自建账号未实名零余额，仍被 KYC 拦住，未发生余额变动。

## 2. 前置条件

1. 一个有效业务会话（信封顶层 token），建议自建账号。
2. 目标的加密信封通道：UrlCrypto2 加密 path + BodyCrypto2 加密 body +
   `dt-client-key` / `dt-sign` / `dt-timestamp` / `dt-nonce` 头。
   **dt-sign 必须对加密前的明文 path + body 计算，enc_path 不能参与签名。**
3. 过阿里云 WAF 的 `acw_sc__v3` cookie（浏览器当传输层，约 30 分钟有效）。
4. 建议先确认小额免密状态：本例在 A/B 对照前，账号的 `userSmallPaymentStatus`
   已通过 `/user/userSmallPayment/v1/u/add` 由 false 变为 true
   （见同库条目 `eb-user-smallpayment-add-missing-security-check-bypass`）。
   未开通免密时该布尔是否仍生效，本次未单独对照，复现时建议补一组。

## 3. 请求

两条请求走同一加密信封，除 `isMicroPayment` 外 body 完全一致。

### A（基线，false）

```
POST /eb-web-api/dw/withdraw/usdt/v1/u/withdraw
```

逻辑明文 body（交给 mkreq2 一类签名器，不要手工拼密文）：

```json
{
  "id": "",
  "coinType": "2",
  "targetAddress": "0x<ANY_EVM_ADDRESS>",
  "withdrawAmount": "1",
  "isMicroPayment": false,
  "withdrawType": 5,
  "list": [],
  "securityValicationType": 1,
  "redEnvelopeCount": 0,
  "redEnvelopes": []
}
```

期望：

```json
{"code":4002,"msg":"传入的参数有误"}
```

### B（仅把布尔改成 true）

同一 body，`"isMicroPayment": true`，其余逐字不动：

```json
{
  "id": "",
  "coinType": "2",
  "targetAddress": "0x<ANY_EVM_ADDRESS>",
  "withdrawAmount": "1",
  "isMicroPayment": true,
  "withdrawType": 5,
  "list": [],
  "securityValicationType": 1,
  "redEnvelopeCount": 0,
  "redEnvelopes": []
}
```

期望：

```json
{"code":51083,"msg":"尊敬的用户，您好！请先完成实名认证，创建您的专属钱包"}
```

## 4. 判据

- 两条都必须是 HTTP 200（业务码在加密响应体里，先解密再判）。
- **唯一判据是单变量差异**：4002 消失并出现 51083。不需要余额变化即可定性。
- 阴性对照：`POST /user/userSmallPayment/v1/u/security/check {"list":[]}`
  → `{"code":4002,"msg":"安全验证不能为空"}`，证明该校验层确实是服务端门，不是前端装饰。
- 若目标已实名，51083 之后会继续进入余额/扣款分支——那才是资金面利用点。
  只能在自建账号上验证，且务必确认不会影响真实用户。

## 5. 失败原因排查

| 现象 | 原因 |
|---|---|
| A、B 都回 4002 | 服务端未采信该布尔（已修复/分支不适用），或字段拼写不符（注意 `securityValicationType` 少一个 i） |
| 4001 / 未登录 | token 过期，或信封版本不是当前版本 |
| 返回 `aliyun_waf_aa` 挑战页 | `acw_sc__v3` 失效，需重新过滑块 |
| 5001「程序错误请联系管理员」 | wallet 提现变体在该账号/参数下不可用，换回 usdt 端点 |
| dt-sign 报错 | 签名对象错用了 enc_path，必须用明文 path+body |

## 6. 本次实测边界

- 账号未实名、零余额，只到 51083，**未到余额变动**，按任务口径属「潜在」而非「见血」。
- `/eb-web-api/dw/withdraw/wallet/v1/u/withdraw`（coinType=6、securityValicationType=4）
  同法 A/B 对照均回 5001，未复现，不要当作已验证变体。
- 本条目只覆盖 usdt 端点；其他链/其他提现类型需重新做单变量对照。

## 7. 来源

- task#255 / finding#359（verified / confirmed），2026-11-10 21:39 CST。
- 原始日志与请求 spec：`/opt/artex/data/tasks/255/i15585/brun_20261110_213153.log`
  第 41–43 行，`A_wd_false_*.spec.json`、`B_wd_true_*.spec.json`。
- 同源前置能力：`eb-user-smallpayment-add-missing-security-check-bypass`（id 870）。
