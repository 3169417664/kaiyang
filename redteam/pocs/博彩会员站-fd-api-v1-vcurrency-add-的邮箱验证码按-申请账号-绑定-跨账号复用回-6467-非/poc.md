## 结论（阴性/封存）
/fd/api/v1/vCurrency/add 的 imageCode（邮箱验证码）校验作用域 **包含申请该码的会员账号**，跨账号复用一律 6467「验证码错误」；也不是按 phone 键控（用 A 自己的已绑邮箱 + C 的码同样 6467）。

## 最小复现（自有账号，site=9037，全部走 /xxxx/ AES 信封）
1. 新账号 C：`/site/api/v1/user/loginRegisterByTg`（alg=none 自建 idToken）→ userId 2535745、isNewUser=true。
2. C 首绑自有邮箱 E_K：`sendCode/one {cate:'1',type:'1',sendCodeNum:E_K,xs_s0:base64(RSA-OAEP-SHA256(E_K))}` → 6000，E_K 真收 6 位码 → `member/bindEmail {email:E_K,code}` → 6000，`member/info` 回读 bindEmail=true。
3. C 取码：`sendCode/one {cate:'1',type:'4',sendCodeNum:E_K}` → 6000，E_K 收到 CODE_K（type=4/cate=1 是前端 account-verification 组件对邮箱发码的 scene：`A(4, n, e)`，n=1）。
4. 跨账号单变量：A 会话（另一自有会员）`/fd/api/v1/vCurrency/add {verifyType:1,alias:'vctest',protocol:'0',imageCode:CODE_K,phone:E_K,address:'T'+33位合成base58}` → **200/len=88/6467「验证码错误」**，`vCurrency/list` 无新增。
5. 变体：phone 换成 A 自己的已绑邮箱、imageCode 仍 CODE_K → 同样 **6467**。
6. 阳性对照（决定性）：C 自己的会话用自己新取的 type=4 码 → **200/6000「success」**。

## 判据
- 阴性成立需同时满足：(a) 跨账号 6467；(b) 不因 phone 变化而改变（说明不是按邮箱键控）；(c) 同一码在申请账号自己的会话上 6000（排除码无效/场景不符/过期）。
- 若 (c) 也是 6467，则第 4 步的 6467 不可归因于账号绑定，本结论不成立。

## 与 kb#634 的关系
kb#634 记录的是 `member/bindEmail` 端点上「码只绑邮箱、跨账号可消费」。本条目说明：**同族产品的其它端点（vCurrency/add）并不共享这一缺陷**，不能把 kb#634 的口径直接外推到资金面的验证码校验点；检测时应逐端点做「A 发码 → B 消费」+ 同账号阳性对照。

## 失败原因对照
- 6467「验证码错误」= 码不在该账号作用域内（本例）/ 码过期 / 已使用；
- 6466「请输入正确的验证码」= 码字段为空；6465「请选择验证方式」= verifyType 未指定；
- 6001 = 无 token；545/空体 = 未走 /xxxx/ 信封或路径未注册；
- 403 = UA 被 WAF 拦（需把 UA 覆盖成正常 Chrome）。