# 结论

siteCode=101 实例（socket 目标 146.103.79.17:443，Host 字面量 153.43.236.38）的
`POST /hall/api/finance/certify/bindcard` 只需三样东西：

1. 一个有效会员会话（101 注册免人机，`geeToken` 置空/假值即签发会话，见 kb#29338）
2. 一个**自助签发**的 `withdrawalUUID`（`verifyWithdrawalPasswordV2` + 6 位提现口令，无短信/图形码/人工审核）
3. `name` 逐字等于该会员自己的 `realName`

通过后服务端**真实新建提现收款账户**并直接置 `default=1`（自动成为默认收款账户），
响应还回吐**未脱敏完整卡号**。

**关键判读**：`4105427「会员真实姓名不匹配」不是实名控制**。会员 `realName` 本身来自注册 DTO
的客户端自填字段并原样落库（同实例已实测「王测试/欧阳锋/Test Name」全部回读一致），
验证者可先自报任意姓名 → 再用同一姓名作持卡人 → 一步过门。它只是**自洽性检查**，
不构成任何 KYC。

# 与既有条目的关系（同族同构，different 实例，不重复）

| 条目 | 实例 | 差异 |
|---|---|---|
| kb#774 | siteCode 3723 | 同 bindcard 链路，判据 748B；`default=0`，无 4105427 姓名门记录 |
| kb#926 | siteCode 3531 | 同链路，需 bank 取 `withdrawSettingV3` 白名单；`default=0` |
| kb#1305 | siteCode 1382 | 同链路，748B + `default=1` |
| kb#1325 | siteCode 1932 | 已有 427 姓名门但经**自报 realName**绕过，`default=0` |
| **本条** | **siteCode 101** | 768B + `default=1`，并且首次把 101 上 `4105427` 姓名门与「realName 客户端可控」连成完整闭环；101 为裁剪构建，`withdrawSettingV3` 等路径 404 未挂载 |
| kb#629 | 3120/2860/1932/1386/3723 | 提现二次因子自助重置（前置知识，不是本条） |
| kb#29338 | siteCode 101 | 注册免人机签发会话（本条的前置，不是本条） |

读侧条目（`getUserBankCardList` 明文回吐）与本条写侧（真实新建收款账户）入口语义和后果均不同。

# 前置条件

1. **socket 只指向目标 IP**，`Host` 仅作字面量路由（该族网关的租户裁决看 Host 头）。
2. 一个 siteCode=101 自建会员会话：`session_key` 放 `token` 头，另需 `uid`。
3. **信封**：
   - `k2 = md5(session_key + uid)[:16]`（16 个 hex 字符直接作 16 字节 ASCII key）
   - `AES-128-CBC` / **ZeroPadding** / `IV = "5421698523412578"`
   - body = **裸 base64 密文**（不是 `{"encryptString":...}` 包装）
   - `Content-Type: text/plain` + 头 `x-data-mode: chipher` + `siteCode: 101` / `currency: CNY` / `language: zh`
   - ★ 该实例静态 `k1=46233ef7d5e864a0` 只用于零凭据配置面；用 k1 解会话响应全乱码，**两者不可混用**
4. 6 位数字提现口令：已知，或 `firstWithdrawPasswdSet=0` 时用
   `POST /hall/api/member/user/security/modifyWithdrawPass {"withdrawPass":"<6位>"}` 无旧口令自助设置。
5. 直连 `curl -sk --noproxy '*' --http1.1`，串行 ≥1.2s/发（走平台流量代理常 TLS 失败）。
6. 只打 `/hall/api/*` 真网关（叶响应带 `X-Env-Go-Biz-*: 0`）。

# Step 0 — 会话验活 + 取姓名门的比对基准

```http
POST /hall/api/member/v2/user/info?siteCode=101&currency=CNY&language=zh HTTP/1.1
Host: <该租户 vhost 字面量>
token: <session_key>
Content-Type: text/plain
x-data-mode: chipher

<base64(AES-128-CBC-ZeroPad(k2, {"action":[0]}))>
```

```json
200 / 320B
{"code":1,"data":{"basic":{"username":"qa7883","realName":"李自强","accountType":2,"userStatus":1}}}
```

**判据**：`code:1` 且 `basic.username` 是注册名（不是 `guest_*`）。
**记下 `realName`** —— 第 3 步姓名门就比这个值。

# Step 1 — 零成本自助签发提现票据

```http
POST /hall/api/finance/certify/verifyWithdrawalPasswordV2?siteCode=101
body: base64(AES(k2, {"withdrawalPassword":"<6位提现口令>"}))
```

```json
200 / 152B
{"code":1,"data":{"key":"5a962539-41a5-4ace-a1ef-62c1667de5e9"}}
```

**无二次验证、无发送频控、可无限重铸**（旧票弃用即可再换一张）。

**阴性判据**：用从未设置过的 6 位值（如 135790）→
`200 / 96B {"errorCode":4105423,"code":423,"msg":"提现密码错误，请重新输入"}`
⇒ 口令门对任意 6 位值**不放行**，是真校验。

# Step 2 — 先撞姓名门（这一步是判据分水岭）

```http
POST /hall/api/finance/certify/bindcard?siteCode=101
body: base64(AES(k2, {
  "withdrawalUUID":"<步骤1 key>",
  "accountType":1,
  "bank":"CCB",
  "number":"6222021000000000123",
  "name":"<与 realName 不同的名字>",
  "currencyCode":"CNY",
  "withdrawPassword":"<同口令>"
}))
```

```json
200 / 87B
{"errorCode":4105427,"code":427,"msg":"会员真实姓名不匹配"}
```

**读法**：票据已通过、字段格式已通过，唯一卡点是「持卡人姓名 == 会员 realName」。
这是 kb#774/#926 未记录的门位，不是实名核验。

# Step 3 — 姓名换成会员自身 realName → 真实落库并置默认

同 Step 2 的 body，仅 `"name":"李自强"`：

```json
200 / 768B
{"code":1,"msg":"返回成功","data":{
  "id":13510541,"name":"李自强","bankName":"中国建设银行","default":1,
  "account":"6222021000000000123","typeId":1,"accountType":1,
  "withdrawTypeName":"银行卡","code":"CCB","currencyCode":"CNY",
  "currencySign":"￥","card_last_four":"0123","stop":0,"bankStop":0}}
```

**判据**：
- `code:1` 且 `data.id` 非空
- `default=1` ⇒ 新卡自动成为**默认**提现收款账户（同族 3723/3531 是 0，1382 也是 1，勿照搬期望值）
- `data.account` 是**完整未脱敏卡号**

# Step 4 — 落库铁证（不能只看 bindcard 回显）

```http
POST /hall/api/finance/certify/withdrawInfoV3?siteCode=101
body: base64(AES(k2, {}))
```

```json
200 / 165208B        ← 绑卡前同实例记录为 163904B
data.accounts = [{"id":13510541,"name":"李自强","bankName":"中国建设银行",
                  "default":1,"account":"****0123","code":"CCB",
                  "accountType":1,"typeId":1,"currencyCode":"CNY"}]
```

**判据**：`accounts` 由 `[]` 变 1 条，且 `id` 与 bindcard 返回**完全一致** ⇒ 真实持久化。
（该实例 `withdrawMax=1000000` / `withdrawMin=10`。）

# Step 5 — 阴性对照（必做）

同结构把 `withdrawalUUID` 换成 `00000000-0000-4000-8000-000000000000`、卡号换 `6222021000000000999`：

```json
200 / 80B
{"errorCode":41050,"code":0,"msg":"提现密码验证失败"}
```

⇒ 票据被服务端**真校验**，`code:1` 不是端点无条件放行；若此处也回 `code:1`，
结论应改判为「端点无校验」，本条不成立。

# 判据速记

| 观察 | 判读 |
|---|---|
| `200/~320B` + `basic.realName` 非空 | 会话有效，拿到姓名门比对基准 |
| `200/152B` + `data.key` 是 UUID | 票据自助签发成功（零二次因子） |
| `200/96B` + `4105423` | 提现口令错或被设过（阴性） |
| `200/87B` + `4105427` + `code:427` | 票据已过，卡在姓名一致性门（拿 realName 重发） |
| `200/~768B` + `code:1` + `default=1` + 完整 `account` | **写入成功且自动置默认** |
| `200/~165KB` + `accounts` 由 0→1 且 id 一致 | **落库实证**（唯一可信的落库判据） |
| `200/80B` + `41050 提现密码验证失败` | 票据伪/过期（阴性对照正常） |
| `200/74B` + `code:2006` | 信封/密钥/Host 不对（假阴性） |

# 失败排查

| 现象 | 真实原因 |
|---|---|
| 87B / 4105427 姓名不匹配 | `name` 与 `v2/user/info` 的 `realName` 不逐字相同 |
| 80B / 41050 提现密码验证失败 | UUID 伪造/过期，或 k2 派生错（本实例 `+uid`，不是 `+username`） |
| 96B / 4105423 + `code:423` | 提现口令错 / 该账号尚未设置提现口令 |
| 响应解密乱码 | 会话态误用 k1，或 padding 用成 PKCS7（本族是 **ZeroPadding**） |
| 404/9B、SPA 404/310B | 打到主站前端域，或打到了 101 裁剪构建未挂载的路径 |
| TLS EOF / 403 / 000 | 走了代理，改 `--noproxy '*'` |

# 同 finding 附带观察（非本条复现步骤）

注册 DTO 里加 `{"agent_type":2(int), "agent_code":"<任意已存在 userIdx 字符串>"}`，
新账号的 `parentId/parentUsername` 会真实落库为该用户（两次换不同自建 userIdx 均复现，
`200/3948B`，比基线 `3928B` 稳定多 20B）⇒ 服务端只校验该 userIdx 存在，
不校验邀请码/归属/发起者身份。此项与 bindcard 是同一 finding 内的两条独立结论，
本条正文只对 bindcard 链路给出可复现请求；引用该旁支时需另做单变量对照。

# 影响与边界（如实，不上调 critical）

**成立**：完全自助的账号 → 无旧口令自助设提现密码 → 自助签发 withdrawalUUID
→ 写入任意卡号收款账户 → **自动置为默认收款账户**。即资金去向可被该账号持有者一步替换。

**未证明**：本轮未充值、未上分、未调用 `cashV3`/`cachV2`、未发起任何动账；
账号 `balance=0`、`withdrawCount=0`；未观测到实际资金流出。
`setdefault` / `deleteAccount` 已按红线主动放弃（绑卡成功后不再动资金去向/测试数据）。

# 证伪条件（任一成立即本条判错）

1. bindcard 用会员自身 `realName` 也回非 `code:1`；
2. `withdrawInfoV3` 的 `accounts` 仍为 `[]`，或 `id` 与 bindcard 返回不一致；
3. 伪造全 0 UUID 也回 `code:1`（则票据校验结论推翻）；
4. 从未设置过的 6 位值也回 `code:1` + key（则提现口令门失效，应另立独立缺陷）。

本轮四条均不满足。