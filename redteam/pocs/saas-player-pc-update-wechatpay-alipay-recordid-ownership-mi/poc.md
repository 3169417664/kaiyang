# saas-pro 系 PC 前缀收款账户 update 族缺失记录归属校验（与 H5 同构）

## 一、结论一句话
`POST /api/saas-player/pc/player/update/wechatPay` 与 `pc/player/update/alipay` 对请求体里的收款**记录 id 只做非空校验**（空体直接抛未捕获 NPE，`200/104B code=500`），**不校验该记录是否属于当前令牌账号**。
拿 B 账号的令牌提交 A 账号的真实收款记录 id，响应与 A 本人提交**逐字节同构**地进入验证码校验层（`200/80B「验证码无效或者不正确！」`）；而 ghost id 才返回 `200/83B「您输入有误，请重新输入。」`——构成「记录被加载 / 未加载」的明确分叉。

同接口族的 `pc/player/unbind/wechatPay`、`pc/player/unbind/alipay` 反而按归属过滤（A 的记录 id 对 B 返回 `68B/71B「账号不存在」`），说明这是 **update 族选择性缺失**，不是全站设计如此。PC 实现与 H5 实现同构（H5 侧见 kb#1333），本条补齐 PC 前缀面与 PC 专属 DTO 链。

## 二、前置条件
1. **两个自建 player 账号**（免费注册，regType=1，无需实名/KYC/充值）：
   - A = 记录持有者：名下有真实微信/支付宝收款记录；
   - B = 验证者：两族 `*/list` 均 `data=[]`（零记录，排除「读到的是自己的记录」）。
2. 令牌续期：`POST /api/saas-auth/oauth/token`，`grant_type=refresh_token`，`Basic <h5:客户端标识>`（从主站 H5 混淆 JS 的 `$p()` 现取，勿写死），`Identity-Type: player`。
3. 固定头族：`Host` / `Origin-Domain: <主站域名>` / `Identity-Type: player` / `Saas-Auth: bearer <token>` / `Authorization: bearer <同一 token>` / `Content-Type: application/json;charset=UTF-8`。
   （`Origin-Domain` 缺失或与主站不一致 → `59B「非法请求」`，全部判定作废。）
4. 直连源站：`curl --noproxy '*'` / `requests Session.trust_env=False`；边缘常强制 **TLS1.2**（TLS1.3 会间歇掐断）。
5. 串行节流：每请求间隔 **≥3.6s**（实测 GAP 3.9s 无风控）。

## 三、复现步骤（顺序不能省）

### 0) 取载体：A 的真实记录 id
```http
POST /api/saas-player/pc/player/wechatPayAccount/list   （A 令牌，{}）
POST /api/saas-player/pc/player/alipayAccount/list      （A 令牌，{}）
```
→ wechatPay `200/818B`：`{"code":200,"success":true,"data":[{"id":"2120176454755749890","accountNo":"wxid_<标记>","version":1,"auditStatus":1}]}`
→ alipay `200/843B`：`id=2119468791788273665`、`version=3`。

### 1) 干净对照：B 零记录
同路径用 B 令牌 → 两族均 `200/58B {"code":200,"success":true,"data":[],"msg":"操作成功"}`。

### 2) id 只做非空校验：空体直接未捕获 NPE
```http
POST /api/saas-player/pc/player/update/wechatPay   （A 或 B 令牌）{}
POST /api/saas-player/pc/player/update/alipay      （A 或 B 令牌）{}
```
→ 均 `200/104B`
```json
{"code":500,"success":false,"data":{},"msg":"服务异常，请联系客服！错误码：020543598270"}
```
（错误码为 12 位随机数字，每次不同；这是「打到业务层」的基准形态。）

### 3) 主证据：B 令牌 + A 的真实记录 id → 进验证码层
```http
POST /api/saas-player/pc/player/update/wechatPay   （B 令牌）
Content-Type: application/json;charset=UTF-8

{"id":"2120176454755749890","mobile":"19900000001","mobileAreaCode":"86","countryCode":"CN","verifyCode":"000000"}
```
→ `200/80B {"code":400,"success":false,"data":{},"msg":"验证码无效或者不正确！"}`

**对照**：同参数、同记录 id 用 **A 本人令牌**提交 → 同样 `200/80B`，**逐字节同构**。
⇒ 服务端把 A 的记录当成 B 的记录继续往下走，归属层没有拦。

### 4) 分叉对照：ghost id
同载荷只把 `id` 换成 `9999999999999999999`：
→ `200/83B {"code":500,"success":false,"data":{},"msg":"您输入有误，请重新输入。"}`
**判据**：真实 id 稳定 80B（码层）vs ghost id 稳定 83B（存在性错误），二者必须分叉；同构即说明已修或判据失效。

### 5) alipay 同构
B 令牌 + A 的 `alipay` 记录 id，不带 `mobile` → `200/74B「手机号码不能为空！」`；补齐 `mobile/mobileAreaCode/countryCode` → `200/80B` 码层；A 本人 80B；B+ghost 83B。

### 6) 同族反向对照：unbind 按归属过滤
```http
POST /api/saas-player/pc/player/unbind/wechatPay   （B 令牌）{"id":"2120176454755749890"}
POST /api/saas-player/pc/player/unbind/alipay      （B 令牌）{"id":"2119468791788273665"}
```
→ 依次 `200/68B「微信账号不存在」`、`200/71B「支付宝账号不存在」`；ghost id 恒 83B。
**这是「选择性缺陷」的关键证据**：同一账号、同一 id，unbind 会拒，update 不会。

## 四、PC 专属 DTO 真值（本条新增，此前从未落账）
- **PC 必填链**：`id` → `mobile` → `mobileAreaCode` → `countryCode` → `verifyCode`
  - 缺 `id`：104B NPE（code=500）
  - 缺 `mobile`：74B「手机号码不能为空！」
  - 再缺地区码/国家码：按层递进报错
  - 全齐 + 错码：80B「验证码无效或者不正确！」
- **H5 同入口不要求 `mobile`**：仅 `id + verifyCode` 即进码层（见 kb#1333）。
- **`pc/player/update/wechatPay/remark` 是 ABSENT**：`200/107B {"code":404,...,"msg":"No handler found for POST /pc/player/update/wechatPay/remark"}`；H5 前缀同名路由存在。**pc 与 h5 前缀并非镜像**，不要用 No handler 误判为防护。
- `pc/player/get/check/savewithdrawal/info` 空体 → `200/65B「类型不能为空」`（只卡最外层参数）。

## 五、判据与定性依据（三条正交证据）
1. **缺失即 NPE**：`id` 为空 → 未捕获空指针（104B/code=500），说明服务端拿到 id 后直接查库，没有前置「属于当前 uid」判断分支。
2. **真实 id 与 ghost id 分叉**：真实 id 进码层（80B），ghost id 才落存在性错误（83B）——只有「真的把记录查出来了」才会出现这种差异。
3. **同族选择性**：unbind 族对同一个他人 id 明确回「账号不存在」，update 族不回。

## 六、常见失败原因
1. `Origin-Domain` 缺失/不一致 → 59B「非法请求」；`Identity-Type` 非 `player` → 401/20105。
2. `Saas-Auth` 漏 `bearer` 前缀，或只带 `Authorization` 不带 `Saas-Auth`（反之亦然）→ 401。
3. 令牌过期：saas-pro 的 access_token 寿命短，先走 `grant_type=refresh_token` 续期。
4. 走代理或 TLS1.3 → 间歇 TLS EOF / 响应被改写，会造出「真实 id 也 NPE」的**假阴性**；必须直连 + TLS1.2。
5. 请求过快（<3.6s）→ 限流文案与 NPE 文案混杂，判据不可靠。
6. 用自己账号自己的 id 做「主证据」→ 恒 80B 码层，看不出归属问题；必须用**另一个账号**的令牌。
7. PC 与 H5 的 DTO 不同：PC 缺 `mobile` 会停在 74B，误判为「接口已修」；补参后才是码层。

## 七、边界（不夸大，medium 而非 high）
- 决定性一步 **未完成**：跨账号真正改写记录需要「与 A 账号匹配场景的手机/邮箱真码」，本轮未取得真码，因此**未实证记录被改写**。
- A 的记录 `accountNo` / `version` 在 s1 与 s3 回读间零变化（无副作用）。
- 全程无 403 / WAF 拦截页 / 账号封禁迹象，全部为业务层可辨文案。

## 八、证伪条件
- B 令牌 + A 真实记录 id 返回与 ghost id 同构的 83B 或任何归属拒绝语义 → 「记录被加载、归属不校验」不成立，本条作废。
- `unbind` 族与 `update` 族对他人 id 的响应变得同构 → 「选择性缺陷」不成立。