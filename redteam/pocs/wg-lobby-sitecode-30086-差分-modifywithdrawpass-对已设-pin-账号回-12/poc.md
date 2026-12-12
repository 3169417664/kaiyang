# siteCode=30086 结算地址替换 + 默认资金下发账户接管（finding_id=214 复核基线）
# 并附与 kb#13392(1517) 的关键差异判据

## 0. 复现骨架（前置与信封，照此可重放）

头（所有请求一致）：
```
siteCode: 30086
currency: USDT
token: <session_key>
device: <带横线的 UUID（本次自造即通过 ⇒ 会话不绑设备）>
x-object-id: {"uid":"<uid>","device":"<同一 UUID>"}
x-version: 9
x-data-mode: chipher
Content-Type: text/plain
```
请求体信封：`AES-128-CBC`，`key = md5(session_key + uid)[:16]`，`IV = 5421698523412578`，
明文 JSON **补零到 16 字节倍数** 后 base64；响应同 key 解。
直连目标（`requests trust_env=False` / `curl --noproxy '*'`），串行间隔 ≥2.7s。
前置：一个有效会员会话 + 该账号提现密码；未设过 pin 的账号可先免验证首设（见 §1 末）。

## 1. 改密分支：30086 已硬化（与 1517 相反）
```
POST /hall/api/member/user/security/modifyWithdrawPass
body: envelope({"withdraw_pass":"<新6位>"})        # 不带旧 pin / secondVerify / loginPass
→ 200/120B {"errorCode":41031247,"code":1247,"msg":"安全配置有更新，请再次操作",
            "extra":{"verifyMethods":{"loginPass":true}}}
```
- 同体重发仍 **1247**；带 `"secondVerify":{}` 仍 **1247**（空对象不能绕过）。
- 随后 `verifyWithdrawalPasswordV2`：新 pin 回 **423**（未写入），旧 pin 仍 `code=1` 并换出 `key`(UUID)。
- 结论：**kb#13392 的「1517 重发仍 code=1 ⇒ 单方面静默改密」不能套用到 30086**；30086 对已设提现密码的账号改密需 loginPass。
- 首设路径仍是缺口：同一账号在 #762 中首次设置（`{"withdraw_pass":"246810","secondVerify":{}}`，无旧 pin/loginPass）返回 code=1 —— 即**未设 pin 的账号仅凭会话即可设 pin**，之后走下游绑定。

## 2. 换 withdrawalUUID（真假 pin 可区分）
```
POST /hall/api/finance/certify/verifyWithdrawalPasswordV2
body: envelope({"withdrawalPassword":"<已知提现pin>"})
→ 200/152B {"code":1,"data":{"key":"<uuid>"}}
对照：错 pin → 200/72B {"errorCode":4105423,"code":423,"msg":"提现密码错误，请重新输入"}
```

## 3. 绑定：accountType=6 与 11 是独立配额
```
POST /hall/api/finance/certify/bindCrypto
body: envelope({"name":"QA","account":"0x<c3add5…60b0>","accountType":11,
                "coinType":"USDT","protocol":"ERC-20","address":"0x<c3add5…60b0>",
                "submit":true,"withdrawalUUID":"<verify 得到的 UUID>"})
→ 200/643B {"code":1,"data":{"id":90097,"default":0,"accountType":11,"withdrawTypeName":"USDT-Ercontrol channel0"}}
```
- accountType=6(TRcontrol channel0) 本账号 4 个槽位占满时回 `41050「账号添加已达上限」`（**注意：与「该提现账号已被绑定过」是不同文案，前者是配额、后者是地址唯一性**）。
- 换 accountType=11(ERcontrol channel0) 立刻成功 → **每个 accountType 各自 accountLimit**，TRcontrol channel0 满额不代表加密绑定通道关闭。
- 错误 withdrawalUUID（全零）→ `41050「提现密码验证失败」`；同址二次绑定 → `41050「该提现账号已被绑定过」`。

## 4. 双端点回读（服务端逐字符落库）
```
POST /hall/api/finance/certify/withdrawAccountInfo   body: envelope({"withdrawAccountIds":[]})
→ {"code":1,"data":{"accounts":[{"id":"90097","account":"0x…60b0"}, ...]}}   # 逐字符一致
POST /hall/api/finance/claim/withdrawAccount         body: envelope({})
→ accounts: [{"id":90097,...}, {"id":630077,"default":1,...}, ...]
```

## 5. setdefault：默认位是全局的，且不做二次认证
```
POST /hall/api/finance/certify/setdefault  body: envelope({"id":"90097","accountType":11})   # 无 pin/UUID
→ 200/88B {"code":1,"msg":"返回成功","data":90097}
POST /hall/api/finance/claim/withdrawAccount → accounts:
  [{"id":90097,"default":1,"accountType":11},{"id":630077,"default":0,"accountType":6},...]
```
- 把 ERcontrol channel0 账户设为默认后，原默认的 TRcontrol channel0 账户 default 由 1→0 ⇒ **default 不按币种分桶，是账户级唯一默认下发账户**。
- 因此「结算地址替换 + 默认资金下发链路接管」只需：会话 + 提现密码（未设则首设）+ 一个全新自有地址；setdefault 这一步完全无认证。

## 6. 充值侧：只暴露字段契约，不含固定结算地址
```
GET /hall/api/lobby/finance/getPayFieldOss?useType=100   （token 头可整删）
→ 200/1536B code=1  1渠道/1字段 dbField=payAccount（付款人钱包地址，客户端提交）
useType=400 → 200/87724B code=1  53渠道/69字段 dbField={account,accountType,paymentQrCode,realName}
```
- 对四档明文全量 grep TRON(`T`+33)/ETH(`0x`+40) 地址 **0 命中** ⇒ 该读口不泄露平台固定收款/结算地址；结算地址=客户端提交 `dbField=account` + 服务端 regExpressions 校验。

## 7. 会话特征
- 自造 device UUID（带横线）被受理，SK 签发 16.5h 后仍 code=1 ⇒ session_key 不绑设备、无短 TTL。
- uid 436985252 的旧 SK 已回 `2006 参数异常`（失效），使用前先跑一次 user/info 判活。

## 8. 边界
本条目全部实测在自有测试账号上完成，未发起真实提现；测试后已 setdefault 恢复原默认账户。