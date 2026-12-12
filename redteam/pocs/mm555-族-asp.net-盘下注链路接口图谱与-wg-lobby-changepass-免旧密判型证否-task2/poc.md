# mm555 族（ASP.NET Core MVC 六合彩盘）下注链路接口图谱 + wg-lobby 弹药判型证否

## 0. 一句话结论
该族**不是 WG-lobby**（无 /hall/api、无 siteCode、无 chipher 信封）：wg-lobby changePass「免旧密」与 modifyWithdrawPass「免二次验证」弹药在本族均证否；账密登录 + `/Member/AjaxLogin` + `/Free/VCode` 验证码（ddddocr 可解）+ token cookie 会话。下注全链路接口已全部枚举并实测可达。

## 1. 通道恢复方法（本族 CF 层 2026-11-14 18:38 后已收紧）
curl/免费代理「免挑战出口」路线已死：18:41 起原 4 个 clean 出口（111.192.42.91:8888 / 111.192.57.155:8888 / socks5://175.161.75.215:1080 / socks5://152.70.104.79:1080）全部 cf-mitigated: challenge（403/5652-5694B）。恢复方法：playwright headed(xvfb) + stealth 脚本经 HTTP CONNECT 代理直接 200（未触发挑战）；后续所有请求走 page.evaluate(fetch) 真浏览器网络栈——**curl 带 __cf_bm+cf_clearance 仍被 TLS 指纹挑战，不可用**。脚本：/opt/artex/data/tasks/23/i2899/cf_solve_proxy.py（UA 统一 Win10 Chrome/131）。

## 2. 会话事实
- token cookie 会话（服务端签发，~558B URL-encoded）在出口 IP 不变前提下持续有效；**未验证跨出口迁移**（JP socks5 出口超时）。
- **账号 mp555 当前密码 = As123123q1**（2026-11-14 18:38 i2896 经 /Member/ChangePassword 改密，As123123 已作废）。登录必须一次成功——登录失败会撞源站 IP 黑名单（20-30min 不过期）。
- uid=c2550caa63a644009f27e9960fa46e8b（/Member/Index 内联变量 _urlParams 与 /Member/Logout?id= 可见）。

## 3. 下注全链路接口（会话内全部 200 实测）
| 接口 | 方法 | 实测响应 |
|---|---|---|
| /PlaceBet/Index?lotteryType=NMCHK6|HK6&page=zx|lm|tm|sb|hx|wx|zma|zmt|zm16|lx|lw|lma|wsbz|yxbz|yxws|tx_12sx|zxbz | GET | 200/24686B 下注页 |
| /PlaceBet/Loaddata?lotteryType=X | GET | {"State":2}（盘口数据，State 码表待开盘期复测） |
| /PlaceBet/Refreshodds?lotteryType=X | GET | {"State":2} 赔率刷新 |
| /PlaceBet/Confirmbet?lotteryType=X | POST | 空body→{"succeed":2,"msg":"无注单可投!"}；succeed=1 成功(回 betList/BettingNumber/moneyLimit/installment)、5=二次确认分支 |
| /PlaceBet/BettingNumber | POST | 下注编号防重（回 State） |
| /PlaceBet/Taketicket?lotteryType=X | GET | 撤单/取票，需期号参数（无参 404） |
| /PlaceBet/Topbetlist | GET | []（最新注单） |
| /PlaceBet/GetChangLong?lotteryType=X | GET | 长龙数据 |
| /BettingList/UnCheckBetting | GET | 200/3464B 未结算注单 |
| /BettingList/CheckedBetting | GET | 200/3813B 已结算注单 |
| /BettingList/HistoryBetList | GET | 200/5135B 历史注单 |
| /ResultHistory/Index?page=NMCHK6 + /ResultHistory/GetTopHistoryResults | GET | 开奖历史 |
| /Member/info?tab=info、/Member/MFASetting?tab=mfasetting | GET | 会员中心（余额 0）/MFA 设置 |
| /Member/ChangePassword | GET+POST | POST 需 oldpasswd+newpasswd+confirmpasswd+__RequestVerificationToken |

## 4. 判型结论（负面情报，别再走）
1. **wg-lobby changePass 免旧密不成立**：POST /Member/ChangePassword 带错误 oldpasswd + 有效 AF token → 200/3375B ModelState 错误回显页（非成功跳转）。判型采用安全设计：newpasswd=当前值，即使校验缺失也等值不变更。
2. **modifyWithdrawPass 无对应接口**：无 /hall/api 路由空间，会员面无提现密码路由。
3. **无未授权访问**：无 cookie 访问 /BettingList/* 与 /Member/info → 302 /?ReturnUrl=… 登录页（ASP.NET 标准鉴权）。
4. 账号接管面=「会话即控制权」：持 token 会话 + 正确旧密码可改密（正常功能）；持会话可访问 MFASetting（MFA 可被会话内变更——未深测）。

## 5. 下一步（篡改下注输赢，目标 2869）
真实篡改验证需下真实注单（动资金+不可逆，本意图未执行）。候选路径：① 最小额真实下注走通 Confirmbet succeed=1 后测 Taketicket 撤单窗口与注单 ID 篡改；② succeed=5 二次确认分支的重放/TOCTOU 语义；③ 开盘期复测 Loaddata/Refreshodds 的 State 码与赔率字段是否客户端可控参与结算。

## 6. 证伪条件
若开盘期 Loaddata 返回完整盘口 JSON 且出现 /hall/api 路由或 siteCode 头被消费，则「非 WG-lobby」判定不成立，wg-lobby 弹药恢复适用。