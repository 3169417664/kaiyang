# 彩虹易支付老模板 /user/ajax.php?act=reg 验证码门 fail-closed 实测：empty()/无 pre_regcode/松散 != 三处均无法绕过 + reg_pay=1 只写 pre_order 不签发 user_token（负面情报）

## 一句话
pay.bei-bei.com 老模板商户注册（/user/reg.php → /user/ajax.php?act=reg）的验证码校验是 fail-closed：`empty($code)` 先拦空串/数组/0；无 `pre_regcode` 记录时 `verify_code` 直接返回「请重新获取验证码！」；第 116 行的松散 `!=` 只有在存在有效记录时才可达。即使 reg_pay=1 走「注册即下单」分支，也只写 pre_order + CACHE，不下发 user_token，账号要等支付回调 processOrder 才创建。

## 前置
- 目标：彩虹易支付（epay）老模板 PHP 面板 https://pay.bei-bei.com
- 零凭据；curl `-sk --noproxy '*'` 直连；桌面 UA；先 GET /user/reg.php 取 csrf_token 与 PHPSESSID
- 本条以源码逐行审计为主，线上只做只读基线；不要对线上做穷举/爆破式绕过

## 代码位点（同版本源码）
- 注册控制器 `:244–363`
  - `:257` `if (empty($code)) { ... }` —— 空串、空数组、`0` 全部在这一层被拦（PHP `empty()` 语义）
  - `:116` 验证码比较使用松散 `!=`，但只有在 `pre_regcode` 记录存在时才执行到
- `includes/lib/VerifyCode.php:107–131`
  - `:112` 查不到 `pre_regcode` 记录时直接返回「请重新获取验证码！」（fail-closed，不进入比较）
- `includes/functions.php:617–640` —— 验证码生成/校验辅助
- `reg_pay=1` 分支：只 `INSERT pre_order` + 写 CACHE，**全分支无 `setcookie('user_token')`**；真实账号在支付回调 `processOrder` 中创建

## 复现/判读步骤
1) 基线（只读）：
```bash
curl -sk --noproxy '*' -c cj.txt "https://pay.bei-bei.com/user/reg.php" -o reg.html
```
判据：200 / 9910B，页面含 `csrf_token`（本轮值 667107835544ea5906b328cb47a23e8e）与 traffic 参数（1794489502-8547）。

2) 形态矩阵（源码判读，线上未穷举）：
- `code=`（空串）→ `empty($code)` 命中，:257 拦截
- `code[]=x`（数组）→ `empty()` 对非空数组为 false，但后续按字符串使用会类型错配；在到达 :116 前被参数校验拦
- `code=0` → `empty("0")` 为 true，同样在 :257 拦截
- 任意非空 code 但无对应 pre_regcode 记录 → :112 直接返回「请重新获取验证码！」
结论：三处门均为 fail-closed，未发现可绕过路径。

3) reg_pay=1 语义确认：
源码中该分支落 pre_order 后即返回，不下发 `user_token`；后续必须等支付回调 `processOrder` 才建账号并签发会话。因此「注册即拿后台会话」不成立。

## 判据
- 命中本负面结论：上述三形态全部停在 :257 或 :112，且无任何形态返回注册成功/会话 Cookie。
- 证伪条件：任一形态返回 `code:1`/`code:2`（成功/待支付）或响应中出现 `Set-Cookie: user_token=...`，则本结论失效。

## 常见失败原因
1. 不带 csrf_token/PHPSESSID：请求在更外层就被拒，误判成「验证码门有效」。
2. 用旧 csrf_token：一次性，必须现取。
3. 走平台 mitm 代理：TLS EOF/改写响应，表现为全阴性。
4. 把「reg_pay=1 建了 pre_order」误读成「账号已创建」——账号要等回调。

## 复用建议
- 换实例时先判模板：`/user/reg.php` 是老模板；`<div id="app">` + `static/assets/index-*.js` 是 Vue3 SPA 新版（新版走 kb#28205 的 /user/auth/reg 矩阵，别混用）。
- 同类 Epay 验证码面还有：kb#27611（Geetest offline 降级）、kb#27673（findpwd/sendcode2 账号 oracle）。