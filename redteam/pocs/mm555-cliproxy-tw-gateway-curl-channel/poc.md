# CliProxy TW 网关 = 免浏览器全自动通道（curl/requests 直穿 CF）

## 判据
- 网关形态：`http://hcsu1286798-region-TW-sid-<任意串>-t-15:ddf168@us2.cliproxy.io:3010`，改 sid 即换出口 IP（实测 live1→i2922x，IP 111.252.111.211→118.232.40.17）。
- requests/curl（默认指纹）经该网关 GET https://9299967204-xy8.mm555.co/Member/Login → 200/7024B「用户登录」页，**无 cf-mitigated、无挑战** —— 与 kb 7222「curl/requests 形态被 CF TLS 指纹挑战证死」不矛盾：那条是 CN 免费代理出口；CF Managed Challenge 按**出口 IP 声誉**定级，TW 住宅网关出口声誉干净，纯 curl 即过。
- 登录全自动成立：GET /Free/VCode → ddddocr 识别 4 位码 → POST /Member/AjaxLogin (account/password/code/mfacode="") → {"State":1,"Msg":"登录成功!"}（05:50Z、05:56Z、05:58Z、06:02Z 四次全成，mp555/As123123q1）。
- sid 死亡表现：ProxyError/000 超时（连接层），换 sid 串即复活；不计入源站黑名单。

## token 会话实测
- token cookie 复用（跨 Session 注入）失败：05:50Z 登录的 token 在 05:53Z 新进程带 cookie 访问 PlaceBet → 302/重定向回「用户登录」页。TTL 分钟级 + 疑似绑定出口 IP，**每轮探测必须现场重新登录**（登录成功不触发黑名单，只有失败才触发）。
- 同一 Session 内登录后立即访问业务页正常（PlaceBet/Index 200/25256B）。

## 期程实测（06:02Z，14:02 UTC+8）
- currentPk：Installments=2026318（上期已开奖）、State=3 休市、OpenTimeStamp=0 → **2026319 期售注窗口尚未开**。2026319 开奖 = 2026-11-15 21:30 UTC+8（13:30Z）。
- 关盘期 4 发 Confirmbet（真实赔率/Odds×1.5/Amount=-5/Odds=99.9）全部 `{"succeed":0,"msg":"已经关盘!","State":3}` —— 服务端开盘校验再次确认，且对负金额/天价赔率也先按关盘拒，未暴露后续校验顺序。
- 脚本：/opt/artex/data/tasks/23/i2922w/poller.py（登录+轮询+开盘自动执行篡改链一体）。