# saas-pro 系 H5 `wallet/drawing` 通道实现分流（实测）

## 结论
`POST /api/saas-player/h5/wallet/drawing` 的密码门与 `bankId` 语义**不是全局一套实现**，而是按 `withdrawalTypeId` 分流：

| withdrawalTypeId | 通道 | 密码门 | bankId 语义 | 门序实测 |
|---|---|---|---|---|
| 12 | 银行卡 | **只判非空**（错误/明文/空密码 MD5 均直达 20328） | 本人已绑定银行卡记录 id | 密码(非空) → 卡记录(20328) |
| 28 | 极速支付宝 | **真查提款密码库**（错误密码 20327） | 本人已绑定**支付宝**记录 id（alipayAccount/list 的 id，auditStatus=1 直审即可用） | 密码(真查) → 支付宝记录(20328) → 短信/绑手机 |
| 27 | 极速微信 | 真查库（错误密码 20327） | 需微信账号（`400 请输入有效的微信账号`） | 密码(真查) → 微信账号 → 短信/绑手机 |
| 36 | k豆钱包 | 真查库（错误密码 20327） | **银行卡**记录 id（传支付宝 id 回 20328） | 密码(真查) → 银行卡记录 |

## 决定性判据（同一账号、同一 bankId，只变密码）
```
# 正控：真密码 md5("W$!"+明文+"*&g@5")，账号已自助设密
POST /api/saas-player/h5/wallet/drawing
{"withdrawalTypeId":28,"amount":1,"password":"<真摘要>","bankId":"2119885905449521154"}
→ 200 len=86 {"code":200,"success":true,"data":{"smsSendFlag":1,"checkBindMobile":1},"msg":"操作成功"}

# 负控：同体换错误密码 md5("W$!"+"WqzTest!9x"+"*&g@5")
→ 200 len=57 {"code":20327,"success":false,"msg":"提款密码有误！"}
```
两发仅差 password 值 ⇒ 该通道真比对库，不是「有值即过」。若把 type12 的「只判非空」结论外推到 28/27/36，会得出错误的安全判断。

## 越门后的落地状态（重要，别误读为出款）
`code:200 {smsSendFlag:1, checkBindMobile:1}` **不是建单成功**，前端语义为「弹短信验证框」：`smsSendFlag==1 ? (showOnlyTelephone=(checkBindMobile)==1, showCheckDialog=!0) : showSuccess=!0`。此时零 orderNo、零提现单、assets 逐字节零变化。

## 完整门序（28/27）
1. 密码 —— 真查库，但**可由玩家自助首设**（`/h5/player/save/withdrawPwd`，自填临时邮箱 sceneId=12 真码即可，见 kb#884）
2. 收款账户 —— 真查库，但**可由玩家自助绑定**（`/h5/player/get/check/savewithdrawal/info`，同包 VO 包装体 + 顶层真码，auditStatus 直审 1，见 kb#763）
3. 短信/绑手机 —— `checkBindMobile=1`；`save/personMobile` 拒绝邮箱真码（码按信道隔离）、发码端点不采信 body.mobile ⇒ 玩家侧不可自助打开
4. 余额 —— 需真实充值

⇒ 前两门均可玩家自助打开，第三门是真正的终结点。评估该族时可据此判断「攻击者还能走多远」。