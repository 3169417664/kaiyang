# 同族博彩站群提现二次因子可自助重置（modifyWithdrawPass → verifyWithdrawalPasswordV2 票据）

## 适用条件与前置
- 目标为同族博彩站群的真实 api_domain（`/hall/api/*` 网关，响应带 `X-Env-Go-Biz-*` 头；主站前端域常回 SPA 404 假阴性）。
  已实测 siteCode **3120**（js.5r.game，主站 5r.game，与 pk177.win 同模板）、**1932**（主站 no1-487.apetcute.com 的 api_domain = ayassesbd.dbsessay.com）、
  **1386**（a13g05s9.gbhhdjsym071508.cc），另 3723 仅证第二因子层级。
- **必须有一个正式（非游客）会员会话的 session_key（放 `token` 头）+ 该账号的登录密码**。
  提现密码改写不需要旧提现密码、不需要短信/邮箱验证码、不需要 GA、不需要人工审核。
- 纪律：只用自己的自建账号、自建登录口令、自建提现密码；不猜他人口令、不发短信、不碰第三方/CDN/支付商；串行 ≥1.5s。

## 信道（两种信封，按站点枚举值）
- `k2 = md5(session_key + uid)[:16]`（部分站点用 username；以基线能解出明文为准）
- **chipher**：`AES-128-CBC / ZeroPadding / IV = "5421698523412578"`，裸 base64 作 body，
  `Content-Type: text/plain` + 头 `x-data-mode: chipher`（1386 / 1932 / 3723 系）
- **json_cipher**：`AES-128-CBC / PKCS7 / 同一 IV`，body = `{"encryptString":"<base64>"}`，
  `Content-Type: application/json` + 头 `x-data-mode: json_cipher`（**3120 系**）
- 共同必带头：`siteCode:<n>`、`platformType`（3120 = 6，旧实例 = 5）、`x-version`（3120 = 7.6.53）、
  `token: <session_key>`（1932 还需 `x-object-id: {"uid":"<uid>"}`），3120 另带 `domain: <主站域名>`
- 必须直连：`curl --noproxy '*'` 或 `urllib ProxyHandler({})` / `requests trust_env=False`

## 四步复现（通用骨架）
0. **字段名基线（空体）**：`POST /hall/api/member/user/security/modifyWithdrawPass`，空体 →
   `200 / 94B {"errorCode":41032006,"code":2006,"msg":"withdrawPass is a required field"}`
   ⇒ 该叶真字段名以服务端回显为准，**不要猜**（本族出现过 `withdrawPass` / `withdrawalPassword` / `withdraw_pass` 三种）。
1. **只给新提现密码** → `200 / 101B {"code":1247,"msg":"安全配置有更新，请再次操作"}` ⇒ 进入二次验证门。
2. **补第二因子（核心）**：
```json
{"withdrawPass":"<新6位>","secondVerify":{"type":6,"passwd":"<登录密码>","loginPass":"<登录密码>","password":"<登录密码>","loginPassword":"<登录密码>"}}
```
→ `200 / 88~109B {"code":1,"msg":"返回成功","time":...,"data":{}}`
   - 1386 实测：secondVerify 内并列四别名可命中（未做单键二分，复现时四别名同带最稳）。
   - 3723 实测口径：唯一有效是 `secondVerify:{"type":6,"loginPass":"<登录密码>"}`；
     把 loginPass/twoStepVerifyInfo.loginPass/secondVerifyInfo.loginPass/password 放顶层均为 41031247 假阴性（见 kb#787）。
   - 1932 用下划线命名：`{"withdraw_pass":"<新6位>","secondVerify":{"type":6,"login_pass":"<登录密码>"}}`。
   - **3120 用驼峰 `withdrawPass` + 四别名**（见下节）。
3. **用新密码换票据**：`POST /hall/api/finance/certify/verifyWithdrawalPasswordV2`，
   `{"withdrawalPassword":"<新6位>","addWithdrawAccountType":15}` →
   `200 / 152~173B {"code":1,"msg":"返回成功","data":{"key":"<uuid>"}}`
4. **对照（证密码门为真实比对）**：同叶错值/旧值 → `200 / 96~113B {"errorCode":4105423,"code":423,"msg":"...password is incorrect..."}`，
   响应头 `X-Env-Go-Biz-Finance-Center` + `X-Env-Go-Biz-Member-Center-V2` 均在 ⇒ 新口令已落库生效、错误值被真实拒绝。

**阴性对照（排除统一拦截层伪造 200）**：同前缀随机 action `POST /hall/api/finance/certify/qaRnd<rand>`（同信封同头族）
→ `404 / 9B "Not Found"` / md5=`9d1ead73e678fa2f51a70a933b0bf017` / 无任何 `x-env-*` 头；
真叶 200 + 带 x-env 头 → 状态码、长度、md5、响应头四处字节级分离。

## siteCode 3120 实测口径（json_cipher + PKCS7，**最能证明「已存在状态下改写」的实例**）
目标 `https://js.5r.game`（主站 5r.game，pk177.win 同模板同运营方），信封 `x-data-mode: json_cipher`，
`k2 = md5(session_key+uid)[:16]`，AES-128-CBC/**PKCS7**，`IV=5421698523412578`，
body `<{"encryptString": base64(cipher)}>`，头 `siteCode:3120` / `domain:5r.game` / `platformType:6` / `x-version:7.6.53`。

- **S1 会话自证 + 前置状态（关键：证明改写前 `hasWithdrawPasswd=false`）**
  `POST /hall/api/finance/certify/withdrawInfoV3`，明文 `{}` →
  `200 / 65857B`，服务端回 `accounts=[]`、`accountsV2=[]`、`withdrawMin:400`、`withdrawMax:50000`、
  `permissionOpt` 显示 `hasWithdrawPasswd=false`
  ⇒ 排除「本来就是空口令 / 本来就没设过」这一替代解释，M2 才有意义。

- **M1 首次设置**（此前未设过提现口令）
```json
{"withdrawPass":"246813","secondVerify":{"type":6,"passwd":"<登录口令>","loginPass":"<登录口令>","password":"<登录口令>","loginPassword":"<登录口令>"}}
```
  → `200 / 109B {"code":1,"msg":"返回成功","time":...,"data":{}}`

- **M2 决定性一发：口令已存在时再次改写，请求体内不存在任何旧值**
```json
{"withdrawPass":"913572","secondVerify":{"type":6,"passwd":"<登录口令>","loginPass":"<登录口令>","password":"<登录口令>","loginPassword":"<登录口令>"}}
```
  → `200 / 109B {"code":1,"msg":"返回成功","time":...,"data":{}}`
  ⇒ 无旧提现口令、无短信码、无邮箱码、无 GA、无人工审核，仅凭登录口令即改写成功。

- **V4 阴性对照（旧值 246813）** → `200 / 113B {"errorCode":4105423,"code":423,"msg":"The withdrawal password is incorrect, please re-enter"}`
- **V5 阳性对照（新值 913572）** → `200 / 173B {"code":1,"data":{"key":"e54f6981-c514-4da8-aa87-ec5fb6b82473"}}`
  ⇒ 改写前值可用、改写后旧值 423、新值铸票成功，三点闭环 ⇒ M2 的 `code:1` 是真实落库，不是 fail-open 空转。

- **票据可无限重铸**：同参 `{"withdrawalPassword":"246813","addWithdrawAccountType":15}` 两连打 →
  两次均 `200 / 173B code:1`，key 分别是 `858d7d08-...` / `2880402c-...`（每次新 UUID、非一次性、无频率限制）。
- **空体报出真字段名**：`verifyWithdrawalPasswordV2` 空体 `{}` → `200 / 86B {"errorCode":41050,"msg":"Password length must be 6 characters"}`
  ⇒ **`41050` 是参数层文案，不能当成「票据校验通过」**，这是本实例最容易误判的地方。
- **票据被下游写面真实采信**：`POST /hall/api/finance/certify/bindcard` 携票 `858d7d08` + 口令 `246813` →
  `200 / 93B {"errorCode":41050,"msg":"Cardholder's name cannot be empty"}`（票与口令两道都过，仅停卡 DTO 字段名）；
  改 `name`/`number` 并换新票 `2880402c` → `200 / 93B {"errorCode":41050,"msg":"Please select a bank"}`（再前进一个 DTO 字段）。
  ⇒ 票据具备真实业务消费价值，不是孤立校验通过。

## 判据
- **改写成功唯一判据**：`code:1`（88~109B 级「返回成功」）。41031247/1247、1201/1203/1204、41032006/2006、
  4021、4025/1129、4105423/423、**41050（参数层）** 一律是拒绝/参数错，不要当成功。
- **票据判据**：`code:1` + `data.key`（UUID）；可重复调用，每次签发新票据（非一次性）。
- **密码门真伪判据**：新值换票成功 **且** 旧值/错值回 423，两者必须同时成立。
- **「已存在状态改写」判据（本类最强形式）**：改写前先证明 `hasWithdrawPasswd` 为 false（首次设），
  再改第二次且请求体内无旧值字段 ⇒ 才排除「本来就没设过」的替代解释。
- 下游 cashV3：携票据 + 完整 DTO 可越过密码门到达金额/余额业务层（1932 实测回 `41050 "Incorrect withdrawal amount"`，不是 423）。

## 失败时的常见原因
- 空体回「xxx is a required field」→ 字段名以服务端回显为准，别猜（`withdrawPass` / `withdrawalPassword` / `withdraw_pass` 三种都有）。
- 200/101B `code:1247` → 缺 `secondVerify` 或 type 码不对；`secondVerify.type=6` 是 LOGIN_PASS 分支
  （前端枚举可能完全不同，照前端码表传参会一路 1247 或落到 GA 分支）。
- `41031247` 恒回 → 第二因子放错层级（顶层 loginPass 等四形态均为假阴性，必须放 `secondVerify` 对象内）。
- 解密乱码 / `200 / 74B「参数异常」` → k2 派生错（session_key 与 uid 必须同账号同站）、
  信封模式选错（把 json_cipher 当 chipher 打）、或 PKCS7/ZeroPadding 用反、或缺 `Content-Type`。
- `404 / 9B` → action 名写错、该 siteCode 未挂载、或方法用了 GET。
- 连续错提现密码 → 部分站点有失败计数（1932 回 1129「下次错误后会冻结10分钟」/ 4025，1386 为 60 分钟级）—— **禁猜口令**。
- 走平台代理/本机代理常被改写为 000/403/代理页 → 务必 `--noproxy '*'` 直连。

## 影响与边界
- **影响（high）**：任何拿到「有效会话 + 登录密码」的一方（凭据复用、会话获取、钓鱼、共享设备、客服协助登录）
  都能把提现密码重置为自己已知的值，原主提现密码立即作废，独占该账号提现权。
  这是提现第二因子的彻底旁路（持久性失效），不是强度问题。
- **组合放大**：同族 `/hall/api/finance/certify/getUserBankCardList` 无身份校验即回吐已落库银行卡姓名/完整卡号/开户行/提现 PIN
  （详见 kb#680，本条不再重复验证）。二者串起来 =「读 PII 拿到 PIN」+「登录密码重置 PIN 门」两条独立路径都能打开提现口令门。
- **边界（如实）**：
  - 各实例均只影响自建账号（3120 为 qa63784kqy7bb / uid=612222278），属「二次因子降级」设计缺陷，
    **非跨账号访问控制验证**；对方站真实会员 PII 泄露由另一个读口造成（kb#680），不要混写。
  - 3120 实例：`accounts` / `accountsV2` 全程零新增、`cashV3` 一包未发
    ⇒ **只主张「提现第二因子被持久旁路」+「票据可无限重铸」+「票据被绑定写面真实采信」，不对资金实际下发做任何断言**。
  - finding 584（1932）亦未执行 cashV3（预算耗尽）；下游可达性由 finding 597 补测（41050 金额层），仍未真实出款。
  - 未改登录密码、未猜口令、未提现、未触达收款方、未碰第三方/CDN/OSS/支付商。
- **与 kb#609 的区别**：kb#609 是零凭据只到字段级 DTO 校验层（低危字段名泄露，明确不构成口令改写）；
  带真实会话时该叶可实际改写提现密码。

## 历史实例
- **siteCode 3120**（主站 5r.game，api_domain js.5r.game，json_cipher/平台类型 6）：
  - task#194 / **finding_id=2672**（本条新增，判据最完整）：自建账号 `qa63784kqy7bb` / uid=612222278，
    16 发串行 2.9s，raw 六件套（.url/.reqbody.json/.plain_req.json/.hdr/.body/.dec）逐字可重放。
    链路：withdrawInfoV3 自证 `hasWithdrawPasswd=false` → M1 设 246813（109B code:1）→ **M2 已存在状态下改 913572、请求体无旧值**（109B code:1）
    → V4 旧值 423 → V5 新值铸票 `data.key` → 同参重铸各签新 UUID → bindcard 携票+口令连过两道、仅停 DTO 字段名。
- **siteCode 1932**（no1-487.apetcute.com / ayassesbd.dbsessay.com）：
  - task#143 / **finding_id=584**：`withdraw_pass` + `secondVerify{type:6,login_pass}` 口径 code:1（88B）→ vv2 152B `data.key`，
    +20 分钟复核仍 code:1；对照错值 113B/423。
  - task#143 / finding_id=597：同链路 cashV3 携票据 → 200/83B `41050 "Incorrect withdrawal amount"`，42 秒三步完成，无 429/无冷却。
- **siteCode 3723**（kb#787，task#142）：坐实 `secondVerify.type=6` 由客户端指定、唯一有效载荷是 `secondVerify.loginPass`。
- **siteCode 1386**（kb 本条，task#164 / finding_id=1367）：首次实测复现，额外坐实本叶 `withdrawPass` 真字段名
  + `verifyWithdrawalPasswordV2` 的 `withdrawalPassword` 字段名 + secondVerify 四别名并列可命中。