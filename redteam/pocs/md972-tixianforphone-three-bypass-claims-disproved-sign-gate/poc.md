# md972/md5892 提现链三条「绕过」主张实测证否（negative）

> 结论先行：持有任意合法会话（含接管来的 token）打到 `tixianForPhone` 后，**以下三条路全都不通**，别再花时间重试。真正的门是「签约态」，不是收款档存在性，更不是 banktype 选择。

## 0. 前置与会话

- 任意有效会员 token（自建注册号即可；账号接管链见 kb#1345）。
- 该后端是**单会话模型**：重新 `login` 会把旧 token 顶掉。症状是后续请求回 60B「登录失效,请重新登录!」，而 `mybanklist` 仍 200 —— 别怀疑参数，重新 login 换 token。
- 全程 `curl -sk --noproxy '*'` 直连 + iPhone/H5 UA，串行 ≥3.2s。
- 先用 `mybanklist{token}` 建基线：`_0000`「返回正确」= 会话有效；63B「请求非法,没有用户信息!」= 没带 token。

## 1. 门序（本轮 5 档矩阵实测真值）

| 请求 | 回执 | 判读 |
|---|---|---|
| `money=99&banktype=1` | 43B「提现金额不能小于100元」 | 金额门（bt1 下限 100） |
| `money=100&banktype=1` | 38B「请先绑定支付宝」 | 过金额门，落签约门 |
| `money=1499&banktype=2` | 44B「不能小于1500元」 | 金额门（bt2 下限 1500） |
| `money=1500&banktype=2` | 38B「请先绑定支付宝」 | 过金额门，落签约门 |
| `money=100`（不带 banktype） | HTTP 500 `Undefined variable: banktype` | 参数缺失，非业务门；也顺便证明 app_debug 开着（参见 kb#526） |

门序：**金额门 → 签约态门 → 余额**。签约态门先于余额（自建号 `tixian_balance=0` 也先报「请先绑定支付宝」）。

## 2. 证否一：banktype=1 不能把 1500 的默认门槛降到 100

- 主张（finding #517）：换 `banktype=1` 银行卡档可绕过最小金额门。
- 实测：`100` 元就是 `banktype=1` **自身**的生产下限（99 即回「不能小于100元」），`banktype=2` 的下限是 1500（1499 即拒）。两档各守自己的下限，**不存在跨档降门槛**。
- 所以「用 bt1 把小额提现放行」在语义上就等于「bt1 正常提现 100 元」，不是绕过。

## 3. 证否二：绑卡成功 ≠ 越过签约门

- `sendPC action=3` 取码 → `ajaxbangdingForPhone{token,banktype=2,bankNumber=<号>,bankMobile=<号>,code}` → 200/35B「绑定成功」。
- `mybanklist{token}` 回读确实出现档：
  `ailarr=[{id:3862,uid:7103,bank:"支付宝",bank_no:"139 **** 04",bank_type:2,is_bind:0,signLink:""}]`
- 但提现仍回 38B「请先绑定支付宝」。
- **判据在 `is_bind` / `signLink`（签约态），不在档是否存在**：`is_bind=0` + `signLink=""` ⇒ 门不放开。
- 试图自助签约：`ajaxSignAlipayPhone{token,id:3862}` → **HTTP 500 调试页**（不是 200 业务回执，通道不可用，不要当成「签名参数错」反复调）。

## 4. 证否三：跨账号 bankId 引用不越权、也不改响应

- 换 `bankId=3849 / 3847 / 3860 / 99999999`（他人或不存在档）五发，回包与用自有档 3862 **逐字节同形**（38B，md5 全为 `7c0db41ea5da4d1bc9f074fbd3393263`）。
- ⇒ 服务端在签约门就先返回了，bankId 的归属校验根本没执行到；这条既不能证明 IDOR，也不能越过门。

## 5. 顺带（正面，但不足以成单）：源码直证提现无短信/资金密码校验

`POST /actForPhone/tixianForPhone?money[]=1` → HTTP 500 / 33756B ThinkPHP 调试页，回吐 `Bank.php:704-731` `tixianForPhone()` 全文。方法体内**无 `sendPayCode` / `sendVarPayCode` / 资金密码（payPwd / withdrawpass）的任何校验调用** ⇒「提现无短信与资金密码二次校验」由源码直接成立。但要真正打出 `_0000` 提现成单仍需越过签约态门，本轮未成单、零资金移动。

## 6. 复打时的判定顺序（省时间）

1. `mybanklist` 先看 `is_bind` / `signLink`：为 0 / 空 ⇒ 任何 `tixianForPhone` 都会回 38B「请先绑定支付宝」，直接停手；
2. 不要在 `bankId` 上做 IDOR 或换档尝试（第 4 节已证否）；
3. 不要把 `ajaxSignAlipayPhone` 的 500 当作参数错误反复试（通道本身 500）；
4. 金额门只用来读配置真值（bt1=100 / bt2=1500），不要当绕过点。

## 7. 边界

仅使用自建账号（`tixian_balance=0`），未触碰真实用户账号、资金与订单。