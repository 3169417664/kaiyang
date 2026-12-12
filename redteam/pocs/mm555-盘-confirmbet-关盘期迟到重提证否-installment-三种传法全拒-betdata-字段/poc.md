# Confirmbet 关盘期迟到重提【证否】+ betdata 字段全量 + 余额阻塞 + OpenTS 时间轴（i3163 / i3419c 双轮合并）

## 1. 结论（负面情报，别再走）
服务端开盘校验只认 currentPk.State，installment 参数不参与放行。两轮共 8+ 种传法实测全部返回同一 58B：
`{"succeed":0,"msg":"已经关盘!","betList":[],"State":3}`
- A. 裸 POST（body: lotteryType=NMCHK6&betNum=10<ms>&prompt=true&gt=A&qf=0&betdata[0][KeyCode]=ZENGX13&betdata[0][Odds]=9.9&betdata[0][DisplayName]=鼠&betdata[0][Amount]=2&betdata[0][isTmb]=false）
- B. URL 追加 `&installment=2026319`
- C. body 加 `installment=2026319` + `betdata[0][Installment]=2026319`
- D. install=abc / betdata[0][Installments]=abc（非法期号）
- E. install=999999（不存在期）
- F. install=2026320（未来期）
- G. 完全不带任何期号字段（严格照 bettingscript.min.js 页面原文）
- H. 仅 betdata 内带 2026319（install 不填）；I. 换盘 MCHK6 同形态
全部与基线**逐字节相同**（cmp 一致）。每发后 getUncheckBetList(installNo="",rows=50) 回读均 `betList:[] , total:0` —— 一行不落库。
→ 已开奖期无法迟到重提/期号穿越；前提坐实：GetTopHistoryResults 显示 2026319 已于当日 21:30 CST 开奖（OpenResult 有值、已开奖 8 小时），而 GetCurrentInstall 仍把它挂当期 State=3——即服务端明知已开奖仍只按当期 State 拒单，改史只能落在 State=1 开盘窗口内。
证伪条件自检：若任一 install 变体回 succeed:1 或非「已经关盘」文案，则本结论即错——全部实测无此现象。

## 2. 余额硬阻塞（先查再打）
GET /Member/Info 查信用额度/余额；PlaceBet 最低投注额=1（succeed:2「注单金额不可以小于最低投注金额：1!」）。余额 <1 时开盘窗也发不出成功单，先解决额度再搓 betdata。

## 3. betdata 字段全量（/default/bettingscript.min.js createBeting）
元素只有 5 个字段：`Amount, Odds, DisplayName, KeyCode, isTmb`。
请求另带：`lotteryType, betNum:"10"+(new Date).getTime()（客户端毫秒时间戳，可任意指定）, prompt, gt:betbase.gameType, qf`。
串关 = betdata 多元素（`betdata[0][...]`、`betdata[1][...]` 递增，jQuery traditional=false 序列化），无独立串关参数。
Confirmbet 响应只回 betList[].Odds/Amount，从不回显 betNum → betNum 唯一约束只能看落库行数。

## 4. 已验证的相邻判据（历史，非单轮触发）
- Odds 客户端值被服务端归一化：提交 Odds=99/999/0.1 多发 succeed:1 但响应/回读 Odds 恒 1.92，Amount 照收（1.5→1.50）→ 赔率入参篡改对结算零杠杆。
- gt 客户端可控且落库：账户业务站点 A 提交 gt=B，回读 OddsType=B（另行条目覆盖）。
- /PlaceBet/Taketicket（GET+POST）均 404/0B，撤单/改单全线收口。

## 5. OpenTS 开盘时间轴破译（i3419c 新增，可推算下次开盘窗）
`GetCurrentInstall` 返回的 `OpenTS` 是**开奖倒计时秒数**：
- State=1（开盘）起 OpenTS≈18948 递减；
- 开奖前约 550s 转 State=2（锁投/封盘）；
- 开奖后 State=3 且 OpenTS=0。
每日期固定 13:30Z（21:30 CST）开奖。推算：下一开盘段约在前一日 08:10Z（16:10 CST）起、持续约 5.25h。
打法：写常驻轮询 GetCurrentInstall，State 从 3→1 即进入篡改链窗口；State=1 转 2 的锁投点用 OpenTS≤550 判定，别在 State=2 后再发。

## 6. 期程/会话
会话被并发踢号（TTL 仅 1-2 发），每发后判 7974B 登录页，DEAD 即换 sid 重登（region-TW 网关每发新登），绝不重试同一发。Host 钉 9299967204-xy8.mm555.co，源站 216.250.97.6。

## 7. 落地物
/opt/artex/data/tasks/23/i3163/：p8_*（三发原文+回读）、p11_minfo.out、longrunner.py。
/opt/artex/data/tasks/23/i3419c/：cb1/cb2/cb3/y1/x1/x2/w1 七发原文（六变体+基线，逐字节 cmp 相同）。