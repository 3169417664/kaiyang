# mm555 盘 Confirmbet 服务端开盘校验判型 + 下注请求协议完整还原（i2902 关盘期实测）

## 1. 会话与通道（复用口径）
- token 会话（i2896 18:38Z 签发）实测 ≥1h 持续有效：19:38-19:55Z 全程 /Member/Index、/PlaceBet/Index 直开即 Welcome（免登录免挑战）。
- 唯一通道：playwright headed(xvfb)+stealth + CONNECT 代理 http://111.192.42.91:8888（CN 住宅，唯一存活出口）；curl/requests 形态已被 CF TLS 指纹挑战证死（kb 7222）。

## 2. 服务端开盘校验【新判型，负面情报】
绕过客户端 confirmbet 的 State!=1 拦截，页内 $.ajax 直接 POST：
`/PlaceBet/Confirmbet?lotteryType=NMCHK6`，体 `betdata[0][KeyCode]=ZENGX13&betdata[0][Odds]=9.9&betdata[0][DisplayName]=鼠&betdata[0][Amount]=2&betdata[0][isTmb]=False&lotteryType=NMCHK6&betNum=10<ms>&prompt=true&gt=A&qf=0`
→ `{"succeed":0,"msg":"已经关盘!","betList":[],"State":3}`（i2902/v2_confirmbet_closedperiod.json）
- 服务端独立校验 currentPk.State，关盘期拒单；请求本身被正常解析（到达开盘检查步），协议格式无误。
- **篡改主链（真实注单→Odds/Amount/betNum 篡改重放→结算影响验证）被关盘期阻塞，需开盘期重派。**

## 3. 期程
每日一期，开奖 LotteryTime=每天 21:30:00（UTC+8）：GetTopHistoryResults 实测 2026318=2026-11-14 21:30:00、2026317=11-13、2026316=11-12。下期 2026319 开奖 2026-11-15 21:30。服务端时间 03:43 仍 State=3 休市、OpenTimeStamp=0 → 开盘窗口在 11-15 白天（具体开盘时刻未观测）。

## 4. 关盘期盘口配置不可得
POST Loaddata/Refreshodds（settingCode=ZENGX,ZX,ZXDS&oddstype=A&companyId=&lotteryType=NMCHK6&install=2026318）→ 11B（{"State":2} 类），无赔率 list。盘口 KeyCode 命名 ZENGX<nn>（ZENGX13=鼠，从下注页 DOM：`<a class=odds id="oddsValue_ZENGX13"><label id="ZENGX13">`，生肖行含号码组 07/19/31/43）。

## 5. 下注请求协议（开盘期篡改链直接可用）
- Confirmbet 体：betdata（jQuery traditional=false 数组序列化 betdata[0][字段]=…）+ lotteryType + **betNum="10"+Date.now()（客户端生成，防重号）** + prompt + gt="A" + qf。
- betdata 元素 = **{KeyCode, Odds, DisplayName, Amount, isTmb}，Odds 客户端可控**（来源盘口配置 f[KeyCode].Odds）；Amount 用户输入。
- 响应：succeed=1 → {betList,BettingNumber,moneyLimit,installment}；succeed=5 → 二次确认分支（页面带 prompt:!0 重发 getBetList()）。
- 注单表列（UnCheckBetting 实测）：单号/下注时间/类型/**下注内容@赔率**/盘口/下注金额/退水(%)/**可赢金额**；已结页加期数/结果。可赢金额按入账赔率×金额结算——**Odds 篡改若被服务端接受即直接放大赔付**。
- 篡改变体清单（开盘期依次测）：①Odds×1.5 重放（新 betNum）②Amount=-5 负数 ③同 betdata 重放（换 betNum 测防重）④succeed=5 分支重放 ⑤Taketicket 撤单窗口（参数名未知，开盘下注后从页面撤单按钮抓）。
- 证伪条件：开盘期若 Confirmbet 对篡改 Odds 返回 succeed!=1 且 msg 提及赔率变化/校验，则「Odds 客户端可控参与结算」假设证伪。

## 6. 旁链判型（只读，未做任何变更）
- MFA：/Member/MFASetting?tab=mfasetting 返回 Google 认证器**绑定引导页**（mp555 未启用 MFA，9101B），持会话者可读全部绑定流程与二维码入口；按 RoE 未执行绑定/关闭。
- token 绑出口 IP：**未决**——6 个 CN/HK 候选出口中 socks5://113.249.111.67:1080 与 http://119.12.161.248:3128 实测仍返回源站 IP 黑名单页（「已被限制」），其余 4 个代理过载/超时未完成加载；无一个非黑名单出口完成验证。
- **黑名单 TTL 修正**：i2891 观察 20-30min 过期；本次实测 i2891 黑名单组出口在 1.5-2h 后仍被拉黑（或被免费代理共用者持续触发续期）——ip_blacklist 组出口短期勿复试。

## 7. 开盘期重派入口
脚本 /opt/artex/data/tasks/23/i2902/bet_probe.py（关盘判型版）：开盘后改下注分支即可，判开盘=页内 evaluate `currentPk.State==1` 或 Loaddata State；token 失效则需重登录（当前密码 As123123q1，kb 7222），单次成功、失败即停防黑名单。