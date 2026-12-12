# saas-pro 系 H5 /api/saas-player/h5/player/update/{wechatPay,alipay} 收款记录归属校验缺失

## 一、结论一句话
`update/wechatPay` 与 `update/alipay` 对请求体里的收款**记录 id 只做非空校验**，不校验该记录是否属于当前令牌账号；
拿别人的记录 id 可以一路走到「验证码校验层」，而随机 id 会在更早的地方抛 NPE —— 两者响应长度/文案明确分叉，
证明「记录被加载了，只是没查归属」。同族 `unbind/*` 与 `update/*/remark` 则按归属过滤，缺陷是**选择性**的。

## 二、前置条件
1. **两个自建 player 账号**（免费注册即可，regType=1，无需实名/KYC/充值）：
   - A = 记录持有者：名下有一条真实的微信/支付宝收款记录；
   - B = 验证者：两族 `*/list` 均返回 `data=[]`（零记录，用来排除「读到的是自己的记录」）。
2. 令牌续期：`POST /api/saas-auth/oauth/token`，`grant_type=refresh_token`，
   `Basic <h5:客户端标识>`（从主站 H5 混淆 JS 的 `$p()` 现取，勿写死），`Identity-Type: player`。
3. 头族固定：`Host` / `Origin-Domain: <主站域名>` / `Identity-Type: player` /
   `Saas-Auth: bearer <token>` / `Authorization: bearer <同一 token>` / `Content-Type: application/json;charset=UTF-8`
   （`Origin-Domain` 缺省回 59B「非法请求」）。
4. 直连源站：`curl --noproxy '*'` / `requests Session.trust_env=False`；边缘常强制 TLS1.2（TLS1.3 会被间歇掐断）。
5. 串行节流：每请求间隔 **≥3.6s**（实测 GAP 3.9s 无风控）。

## 三、复现步骤（四发定型，顺序不能省）

### 0) 取载体：A 的真实记录 id
```http
POST /api/saas-player/h5/player/wechatPayAccount/list
(同头族，A 的令牌)

{}
```
→ `200 / 818B`
```json
{"code":200,"success":true,
 "data":[{"id":"<19位雪花id>","accountNo":"wxid_<测试标记>","version":1,"auditStatus":1}]}
```
支付宝同族：`POST /api/saas-player/h5/player/alipayAccount/list` → `200/843B`，`id` / `accountNo` / `version` / `remark`。

### 1) 干净对照：B 零记录
```http
POST /api/saas-player/h5/player/wechatPayAccount/list  （B 的令牌）{}
POST /api/saas-player/h5/player/alipayAccount/list      （B 的令牌）{}
```
→ 均 `200 / 58B` `{"code":200,"success":true,"data":[],"msg":"操作成功"}`

### 2) id 只做非空校验：空体直接未捕获 NPE
```http
POST /api/saas-player/h5/player/update/wechatPay   （B 的令牌）{}
POST /api/saas-player/h5/player/update/alipay      （B 的令牌）{}
```
→ 均 `200 / 104B`
```json
{"code":500,"success":false,"data":{},"msg":"服务异常，请联系客服！错误码：<12位随机数字>"}
```
**这一步同时是「错误码计数器」提示**：缺 id = 104B / code=500 / 带错误码，可作为后续判定「这发有没有真正打到业务层」的基准形态。

### 3) 主证据：B 的令牌 + A 的真实记录 id → 进验证码层
```http
POST /api/saas-player/h5/player/update/wechatPay
(同头族，B 的令牌)

{
  "id": "<A 的真实 19 位记录 id>",
  "mobileAreaCode": "86",
  "mobile": "199XXXXXXXX",
  "accountNo": "wxid_<A 记录里的 accountNo>",
  "realName": "<任意标记串>",
  "wechatPayVO": { "...": "照 UI 正常提交结构填写" },
  "verifyCode": ""
}
```
→ `200 / 80B`
```json
{"code":400,"success":false,"data":{},"msg":"验证码无效或者不正确！"}
```
**关键**：这个响应与「A 本人令牌打自己记录 id」**逐字节同构**。说明记录被成功加载、归属层没有拦，
服务端是把 A 的记录当成 B 的记录继续往下走了（下一步才是验证码场景匹配）。

### 4) 分叉对照：ghost id
同载荷，只把 `id` 换成随机 19 位数字（如 `2320191258123456789`）：
→ `200 / 104B` `{"code":500,...,"msg":"服务异常，请联系客服！错误码：<另一串数字>"}`

**判据成立条件**：真实 id 稳定 80B（码层），ghost id 稳定 104B（NPE）。二者同构即说明该接口已修或判据失效。

### 5) 同族对照：unbind / remark 按归属过滤
```http
POST /api/saas-player/h5/player/unbind/wechatPay          （B 令牌）{"id":"<A 的真实记录 id>"}
POST /api/saas-player/h5/player/update/wechatPay/remark   （B 令牌）同 id
POST /api/saas-player/h5/player/unbind/alipay             （B 令牌）同 id
```
→ 依次 `68B「微信账号不存在」` / `71B「微信账号不存在！」` / `83B「<支付宝账号>不存在」`；
A 记录 `accountNo` / `version` 回读零变化。
**这组对照是判「选择性缺陷」的证据**：同一账号、同一 id，unbind 族会拒，update 族不会。

## 四、同族测面字典（同批实测，可直接复用）
以下端点在本环境均 `PRESENT`，且**只卡在最外层参数/存在性校验**，未触及归属层，
可作为「改绑/解绑族还有哪些面」的入口清单：

| 端点 | 空体响应 |
|---|---|
| `pc/player/update/bankCard` | `200/71B`「银行名称不能为空」 |
| `pc/player/virbank/unbind` | `200/83B`「解绑虚拟币地址时记录为空」 |
| `pc/player/get/check/savewithdrawal/info` | `200/65B`「类型不能为空」 |
| `h5/player/unbind/wechatPay` | `80B` 存在性文案 |
| `h5/player/unbind/alipay` | `83B` 存在性文案 |
| `h5/player/virbank/unbind` | `83B` 存在性文案 |

读面空档（不是缺陷，只是没有 handler / 空模板，避免误判）：
`h5/player/bankCard/list` 97B、`h5/player/virbank/list` 96B、`pc/player/virbank/get` 95B 均为 `No handler found`；
`obtain/bankCard` 200/581B 为空模板；`virBank` 条件列表两账号均 58B `data=[]`。

## 五、为什么界定为「归属校验缺失」而不是普通报错文案
三条正交证据：
1. **缺失即 NPE**：id 为空 → 未捕获空指针（104B/code=500），说明服务端拿到 id 后直接查库，没有前置的「属于当前 uid」判断分支。
2. **真实 id 与 ghost id 分叉**：真实 id 进码层（80B），ghost id 才 NPE（104B）—— 只有「真的把这条记录查出来了」才会出现这种差异。
3. **同族选择性**：unbind / remark 对同一个他人 id 明确回「账号不存在」，update 族不回 —— 不是全站设计如此，是这一族漏了。

## 六、边界（不夸大）
- 决定性一步 **未完成**：跨账号真正改写记录需要「与 A 账号匹配场景的邮箱/手机真码」，本轮未取得，因此没有实证记录被篡改。
- A 记录 `accountNo` / `version` 回读零变化（无副作用）。
- 全程无 403 / WAF 拦截页 / 账号封禁迹象，全部是业务层可辨文案。
- 因此定 **medium**：面已确证（归属缺失 + 可加载他人记录），闭环未确证。

## 七、失败时的常见原因
1. `Origin-Domain` 缺失或与主站域名不一致 → 59B「非法请求」，所有判定作废。
2. `Identity-Type` 不是 `player` → 401 / 20105「无效的身份类型」。
3. `Saas-Auth` 漏了 `bearer` 前缀，或只带 `Authorization` 不带 `Saas-Auth`（反之亦然）→ 401。
4. 令牌过期：saas-pro 的 access_token 寿命短，先走 `grant_type=refresh_token` 续期，不要复用旧串。
5. 走代理或 TLS1.3 → 间歇 TLS EOF / 响应被改写，会造出「真实 id 也 NPE」的**假阴性**；必须直连 + TLS1.2。
6. 请求过快（<3.6s）→ 业务层限流文案与 NPE 文案混在一起，判据不可靠。
7. 用自己账号自己的 id 做「主证据」→ 恒 80B 码层，看不出归属问题；必须用**另一个账号**的令牌。

## 八、证伪条件
- B 令牌 + A 真实 id 返回与 ghost id 同构的 NPE / 归属拒绝语义 → 「记录被加载、归属不校验」不成立，本条作废。
- `unbind` 族与 `update` 族对他人 id 的响应变得同构 → 「选择性缺陷」不成立。