# 第二套真实提现契约 /api/transaction/create 复现手册（铸币链出款侧）

> 关联：id=650（匿名券码泄露→/api/verify-code 铸币）、id=652（注册奖励+Lucky Spin+签到铸币→/api/user/withdraw）。
> 本篇增量：出款侧真实下单入口是 **/api/transaction/create**，不是 /api/user/withdraw；后者只回 success 不落库。

## 一、前置
- 目标：Express 风格自研 JSON API，`/api/*`，鉴权 `Authorization: Bearer <member_token>`，前端 SPA。
- 直连 HTTPS（`--noproxy '*'`），固定浏览器 UA（curl_cffi chrome131 类）。
- 需一个自注册会员账号（无验证码/OTP），且已用铸币链把余额刷到 > minWithdraw（本例 50000）。
 - 铸币走 id=650 券码路径（POST /api/verify-code 同码可重复领取）或 id=652 奖励路径。
- 无需商户号/签名密钥/证书：会员 token 即是全部凭证，出款侧无签名。

## 二、出款链路还原（从任意可见点还原）
1. **发起接口**：`POST /api/transaction/create`
2. **提现参数**：`{userId, username, type:"withdraw", amount, method, accountInfo, note}`
 - `method` 如 "BCA Transfer"；`accountInfo` 是自由文本"银行 - 账号 a.n 户名"，**服务端不校验与注册账户是否一致**（收款可自填）。
3. **单笔/日限额**：由前端/js 中 minWithdraw（本例 50000）与 amount 字段体现；超额会被余额校验拦（见 id=652 的超额负控 400）。
4. **风控规则**：仅校验 Bearer token 归属 + 余额充足；无二次资金密码/OTP/设备校验。
5. **对账与回调**：工单状态经 `GET /api/user/transactions?token=&userId=&username=&type=withdraw` 查询；状态机 pending → (需 Master Admin 审批) completed。
6. **两套契约**：`/api/user/withdraw`（旧，回 success 但不落库=账务阴影）与 `/api/transaction/create`（真，落库+扣款）。

## 三、实测请求/响应（去敏，按序）
```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 ... Chrome/131 ...'
B=https://TARGET
TOK='<member_token>'; UID='<userId如 W88-xxxxx>'; UN=<username>

# STEP0 复核铸币后余额（应 > minWithdraw）
curl -sS --noproxy '*' -A "$UA" "$B/api/auth/me?token=$TOK"
# → {"user":{...,"balance":94777}}

# STEP1 发起提现（真实记账契约；无二次认证/签名；accountInfo 自填）
curl -sS --noproxy '*' -A "$UA" -H "Authorization: Bearer $TOK" -H "token: $TOK" \
 -H 'Content-Type: application/json' -X POST \
 -d "{\"userId\":\"$UID\",\"username\":\"$UN\",\"type\":\"withdraw\",\"amount\":50000,\"method\":\"BCA Transfer\",\"accountInfo\":\"BCA - <自控账号> a.n <户名>\",\"note\":\"Penarikan ke Rekening Member\"}" \
 $B/api/transaction/create
# → 200 {"success":true,"message":"Permintaan penarikan berhasil dikirim! Dana sedang diproses.",
# "transaction":{"id":"TRX-077666","type":"withdraw","amount":50000,"status":"pending"},"newBalance":44777}

# STEP2 复核余额扣减
curl -sS --noproxy '*' -A "$UA" "$B/api/auth/me?token=$TOK"
# → balance:44777

# STEP3 对账：查工单是否落库
curl -sS --noproxy '*' -A "$UA" "$B/api/user/transactions?token=$TOK&userId=$UID&username=$UN&type=withdraw"
# → {"total":1,"transactions":[{"id":"TRX-077666","type":"withdraw","amount":50000,"status":"pending"}]}
```

## 四、判据
- **受理并真实记账**：STEP1 返回 `success:true` + `target128.example.com=TRX-xxxxx` + `newBalance` 按 amount 扣减。
- **确实落库（关键，区别于 /api/user/withdraw）**：STEP3 `total>=1` 且能查到同 id 的 pending 工单。
 - 若 STEP3 `total=0`：走的是 `/api/user/withdraw` 那套账务阴影，**不是**真实下单，别当成功。
- **到账**：仅当工单 status 变 completed 且银行侧/对账可见款项才算到账；`pending` **不等于到账**。

## 五、失败与常见原因
- `amount` 超余额 → 400「Saldo akun tidak mencukupi」：先铸币到 > amount（id=650/652）。
- 只有 Bearer 缺 `token:` 头 → 部分路径 401：两个头都带上。
- `/api/user/withdraw` 回 success 但 transactions 空：这是旧契约，换 `/api/transaction/create`。
- 工单长期 pending：需 Master Admin 手动审批出款，admin 面鉴权完整，无法自动化旁路 → 记录为「链路打通、工单 pending、未到账」。
- `/api/transaction/create` 404/字段不符：站点换了契约，去前端打包 js（/js/*.js）grep `transaction/create` 与 `type:"withdraw"` 重新对齐字段。

## 六、修复建议
- 只保留一套提现契约，删除 `/api/user/withdraw` 这类"回 success 不落库"的旧入口，统一走事务落库。
- 提现二次认证（资金密码/OTP）、收款账户与实名注册强绑定 + 变更冷却。
- 前端不硬编码券码；券码服务端签发、一次性、绑定用户次数（见 id=650）。
- 赠金与可提现余额隔离，提现校验真实充值流水覆盖（见 id=652）。
