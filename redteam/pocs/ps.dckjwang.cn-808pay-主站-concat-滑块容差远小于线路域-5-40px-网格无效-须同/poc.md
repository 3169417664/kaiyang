# ps.dckjwang.cn CONCAT 验证码：容差窄，非线域 ±5% 网格

## 现象
- `GET /api/v1/auth/captcha/v2/get?type=CONCAT`（经 /svc 信封）→ 只下发 `data.randomY`，不下发 randomX；`templateImage` 恒为 null，只有 `backgroundImage`（600x300 JPEG）。
- `POST /api/v1/auth/captcha/check {id,payload:{bgImageWidth:600,bgImageHeight:300,startSlidingTime,endSlidingTime,trackList:[down(0,0),move(delta/2,0),up(delta,0)]}}`
  - 每张新图只猜一个 delta、步长 40px（70..590，14 张图）→ 14/14 `{code:0,data:false}`。
  - 同一个 captchaId 连续换 delta（20..580）→ 全 false，但**不会**返回 10002，说明失败不烧 cid。
  - 既往成功样本（i19253 solved_*.json）delta=170/181/206/290/163/451，全部由同一 cid 上 step=1 全宽扫描得到；接缝估计 ±4/±14 候选多轮失败。

## 结论
ps 主站 check 容差远小于 600px×5%=30px，接近逐像素精确匹配。要与 ps 交互做口令验证，必须：
1. 先取一张图，在**同一 captchaId** 上 `for s in range(2,599)` 逐像素提交；
2. 命中即拿该 cid 立刻用（一次性，TTL 数十秒~分钟）；
3. 每次 check 经记录代理约 1.1–1.4s，全宽约 11 分钟 → 分两段跑并落盘进度，或先做粗扫（step 10）缩小窗口再精扫。

## 适用范围
仅 ps.dckjwang.cn / jtp 后端主站。线路域（synchronization.ytwaml.com 等，KB#39603）仍是 ±5% 网格可用，两者不要混用。