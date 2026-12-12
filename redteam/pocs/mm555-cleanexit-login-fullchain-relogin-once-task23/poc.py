# 干净出口→单发登录→会话全链（i2950 实测 2/2 成功）
## 流程
1. oracle：GET https://9299967204-xy8.mm555.co/（字节匹配判型，requests r.text 会 latin-1 乱码必须用 r.content）：cf-mitigated 头=cf_challenge；「暂时不能在您所在」=geo；「已被限制/多次登录失败」=blacklist；200+「用户登录」(7974B)=clean。非 clean 绝不碰登录。
2. GET /Member/Login → GET /Free/VCode（ddddocr，识别非 4 位 alnum 重拉，重拉不算登录失败）→ 单发 POST /Member/AjaxLogin?_=rand，body: account=mp555&password=As123123q1&code=<ocr>&mfacode= → {"State":1,"Msg":"登录成功!","LoginInfo":{"PreviousIP":..,"CurrentIP":..}}
3. 立即同进程抓数（token 分钟级短命+绑出口 IP，跨出口必 302）：/Member/Index(200/26KB title=Welcome, userloginId=mp555, _urlParams=uid=c2550caa63a644009f27e9960fa46e8b)、/Member/info?tab=info(66KB,余额0)、/PlaceBet/Index?lotteryType=NMCHK6&page=zx(currentPk JSON)、/BettingList/UnCheckBetting。
## 关键判型（本轮新证）
- token 跨出口迁移不成立（TW 出口签发 token 经 CN 出口 302 回登录页）；免费出口抖动（111.192.57.155:8888 死~3min 后复活）会连带杀会话，驻留入口必须「出口自愈+自动重登录」而非常驻 cookie。
- currentPk.State：3=休市（OpenTimeStamp=0）；==1=开盘可下注。2026-11-15 06:01Z 仍 State=3，2026319 期 21:30 UTC+8 开奖。
- watcher.py 常驻：oracle→ensure_exit（失活自动 rescreen i2915）→session_alive→login_once（失败立即弃出口防黑名单）→State==1 自动开火 confirmbet 篡改链（A_normal/B_odds×10/C_negamt -5/D_both+入账核实）。
## 产物
/opt/artex/data/tasks/23/i2950/{full_chain.py,watcher.py,bet_*.json,member_*.html,last_login.json,chain_result.json}
## 证伪
若 AjaxLogin 对正确口令+正确验证码仍 State!=1，或 clean 出口登录后仍 302，则本链失效。