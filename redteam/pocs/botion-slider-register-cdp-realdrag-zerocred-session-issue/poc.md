# 结论

同族博彩站群（实例 A siteCode=1386 / 实例 B siteCode=1565）的**注册接口**行为验证（botion 滑块，`register_validate_mode=6` / `registerDeviceVerify=1`）可被 **headless Chromium + CDP 真实鼠标事件、零凭据、一次拖拽** 穿过：

- 站点自身 `GET https://bcaptcha.botion.com/verify?...&w=6` → `status=success` / `result=success` / `fail_count=0`
- 站点自身续跑 `POST /hall/api/member/register` → `200 / 4224B`，解密后 `code:1`
- **注册成功即签发完整会话三件套**：`session_key`(39B) / `jwt_token`(411B) / `userkey`(342B)
- 该会话把 `finance/certify/withdrawInfoV3` 从 guest 态 95B「您的账号无权限，请联系客服」推到 **200 / 160920B 全量提现配置**

全程 **0 次** `Runtime.evaluate` 改滑块值，**0 次** 伪造 `w` / `lot_number` / `pass_token` / 轨迹；`w` 与 `payload` 均由站点自身 `botion.js` 生成报送。

> 本条是**注册面**，且**不需要任何已有账号**。与 kb#1260（登录面、需已知口令的自有账号、定级 medium）是两条不同的入口；差异详见文末。

# 实例索引

| 实例 | siteCode | 入口 | lot / ypos | 缺口解 | /verify | register | 会话 |
|---|---|---|---|---|---|---|---|
| A（原条目） | 1386 | `https://146.103.79.17/`（api_domain `a13g05s9.gbhhdjsym071508.cc`，等价 157.185.143.96 + Host） | `2fb3cb01a09544fc9d3e88e14272d9f0` / 65 | 对比度 x=164 y=62（score 68.8） | success / fail_count=0 / score=3 | 200 / 4224B / code:1 | 三件套 39B/411B/342B；user/info 200/320B；withdrawInfoV3 200/160920B |
| B | 1565 | `http://107.149.76.197:5092/?siteCode=1565` | `7f867c08aa614fa8a9e1e8dd8ec09edd` / 40 | 对比度+NCC+ypos 带内合成 x=194 y=37（contrast 62.9 / ncc 0.5263） | success / fail_count=0 / score=4 | 200 / 4224B / code:1 | 三件套 39B/411B/342B；account_type=2；资金面判活未发 |

# 适用面

任何用 botion 滑块（`bcaptcha.botion.com/load` + `payload_protocol=1`）做**注册**前置门的站点。`register_validate_mode=6`、`registerDeviceVerify=1` 是同族站群的常见注册侧配置。

三个判据，缺一不算过门：

1. 首发 `POST /hall/api/member/register` → `200 / 94B` `{"errorCode":41001124,"code":1124,"msg":"<32hex captcha_id>"}`（行为验证是真前置门）
2. 站点自身 `/verify` → `result=success` **且** `fail_count=0`
3. 再发 `POST /hall/api/member/register` → `code:1` 且 `session_key` / `jwt_token` / `userkey` 三件全非空

页面 tips 文案、滑块是否跟着动、`w` 是否发出——都**不是**判据。

# 前置条件

1. **零账号零凭据**（这是与登录面打法最大的区别）。
2. headless Chromium 可跑 + 能直连 CDP：
   `--headless=new --no-sandbox --disable-gpu --remote-debugging-port=9533 --ignore-certificate-errors --no-proxy-server --disable-dev-shm-usage`
3. 裸 WebSocket CDP 客户端（`GET /json/list` 取 `webSocketDebuggerUrl`，手写 WebSocket 帧约 130 行即可；不必装 playwright/selenium）。
4. python3 + numpy + Pillow（缺口定位）+ pycryptodome（解密文）。
5. 直连目标与 `bcaptcha.botion.com` / `static.botion.com`，不要走会改 TLS 指纹或注入页面的代理。
6. 一套自建 QA 账号/口令（示例：`<TEST_USER>` / `<TEST_PASS>`，真实姓名用一个自造中文名，邀请码留空）。

# Step 0 — 取 guest staticToken，派生加密密钥 k1

```http
GET /hall/api/gohal/getSysInfo?siteCode=<sc>&os_type=4 HTTP/1.1
Host: <API_HOST>
siteCode: <sc>
currency: CNY
```
```json
200 { "code": 1, "data": { "token": "<GUEST_TOKEN>" } }
```
```
k1 = md5(GUEST_TOKEN + md5(GUEST_TOKEN).hexdigest())[2:18]   # 16 个 hex 字符，直接作 16 字节 ASCII 密钥
信封：AES-128-CBC / ZeroPadding / IV = "5421698523412578"（16 ASCII）
```
> `GUEST_TOKEN` 只是密钥材料，**不参与鉴权**，站点级公开、跨会话不变（实例 B 复核：`b2e3d672-9d88-47a7-81b4-9d7ffc62054f`，k1=`46233ef7d5e864a0`）。

# Step 1 — 打开注册弹窗并真实回填（本面与登录面相反）

```
CDP Page.navigate  https://<MAIN_HOST>/
CDP Input.dispatchMouseEvent  点击顶部「登 录 注 册」
# ！！不要点「登 录」页签：注册弹窗默认就停在【注 册】页签，input 全部可见
# 逐框：getBoundingClientRect → mousePressed/mouseReleased → 校验 document.activeElement===input → Input.insertText
CDP Input.dispatchMouseEvent  点击「请输入账号」框 → Input.insertText "<TEST_USER>"
CDP Input.dispatchMouseEvent  点击「密码」框     → Input.insertText "<TEST_PASS>"
CDP Input.dispatchMouseEvent  点击「再次输入密码」框 → Input.insertText "<TEST_PASS>"   # 实例 B 为 4 框，无此框
CDP Input.dispatchMouseEvent  点击「真实姓名」框  → Input.insertText "<自造中文名>"
# 邀请码留空
CDP Input.dispatchMouseEvent  点击「我已满18岁…《用户协议》」
```

**判据**：
- 每个 input 的 `document.activeElement === input`（命中后才 insertText），`input.value` 已回填
- 协议 `input.checked === true`
- 实例 B 回显：`[{ph:请输入账号,val:<TEST_USER>},{ph:请输入密码,val:<TEST_PASS>},{ph:请输入真实姓名,val:<自造名>},{ph:请输入邀请码,val:''}], cb=[true]`

**注意**：kb#1260 的登录面必须先点 `.ui-tabs` 的「登 录」页签，账号/密码框才可见；**注册面不需要**，点了页签反而会切走，是这里最常见的卡点。

**位移坑（实例 B 实测）**：弹窗有位移，**一次性批量取 rect 会让多个框读到同一 y**，只填进账号并触发前端「密码不能为空」。必须每框单独重取 rect + activeElement 校验。

# Step 2 — 提交被 1124 拦下，站点自身触发 botion /load（抓当轮素材）

```
CDP Input.dispatchMouseEvent  点击弹窗「注 册」按钮
```
站点自身发出：
```http
POST /hall/api/member/register HTTP/1.1
Host: <API_HOST>
siteCode: <sc>
currency: CNY
x-data-mode: chipher
Content-Type: text/plain

<base64(AES-128-CBC/ZeroPadding(k1, IV=5421698523412578, 注册 DTO))>
```
```json
200 / 94B  {"errorCode":41001124,"code":1124,"msg":"<32hex captcha_id>"}
```
> 本条实测为**裸 base64 体**（不是 `{"encryptString":"..."}` 包裹）。以站点自身请求为准，不要手搓信封结构；注册 DTO 的字段名同理，直接复用站点自身请求体。

紧接着站点自身：
```http
GET https://bcaptcha.botion.com/load?captcha_id=<CAPTCHA_ID>&client_type=web&lang=zho HTTP/1.1
```
```json
200 {"status":"success","data":{
  "lot_number":"<LOT>",
  "captcha_type":"slide",
  "ypos":65,
  "bg":"pictures/v4_pic/slide_2021_07_14/summer4/bg/<hash>.png",
  "slice":"pictures/v4_pic/slide_2021_07_14/summer4/slide/<hash>.png",
  "pow_detail":{"bits":0}
}}
```
素材 URL 拼 `https://static.botion.com/` + 相对路径即可下载（bg 300x200，slice 80x80）。
`pow_detail.bits=0` ⇒ 无 PoW，可匿名无限重取。实例 B 的素材族为 `Group590`（ypos=40）。

**必须用当轮素材**：旧 lot 已作废，用旧图必失败且会累计 `fail_count`。

# Step 3 — 缺口定位（对比度法；纯 SSD 在本系列素材上 y 轴跑偏）

```python
# a) mask：slice 的 alpha > 128
mask = np.array(Image.open(slice_png).convert("RGBA"))[:, :, 3] > 128
# b) 6px 膨胀环
dil  = np.array(Image.fromarray((mask*255).astype("uint8"), "L")
                .filter(ImageFilter.MaxFilter(size=13))) > 128
ring = dil & (~mask)
# c) 对比度法：最大化 |luma(patch[mask]).mean() - luma(patch[ring]).mean()|
luma = lambda a: a[..., 0]*0.299 + a[..., 1]*0.587 + a[..., 2]*0.114
best = max(((abs(luma(bg[y:y+80, x:x+80])[mask].mean()
               - luma(bg[y:y+80, x:x+80])[ring].mean()), x, y)
            for y in range(0, 200-80+1) for x in range(0, 300-80+1)),
           key=lambda t: t[0])
# d) y 最终以 /load 的 ypos 为准，在 ypos±3 带内取对比度最优
```

**实测对照**：

| 实例 | 方法 | 解 | 结论 |
|---|---|---|---|
| A（summer4, ypos=65） | 对比度法 | **x=164 y=62**（score 68.8，inside 86.5 / ring 155.3），top5 全落 x=162~164 / y=62~66 | 采用 |
| A | ypos=65±3 带内最优 | 仍为 x=164 y=62 | 一致 |
| A | 纯 SSD（RGB，mask 内） | x=187 y=0（y 轴错位 62px） | **不能单独用**，仅作 x 交叉校验 |
| B（Group590, ypos=40） | 对比度 + NCC + ypos 带内 z 分合成 | **x=194 y=37**（top1 score 6.11；contrast 62.9 / ncc 0.5263） | 采用 |

> 可复用判据：**botion 系列素材必须用「alpha 掩膜内均值 vs 膨胀环均值」的对比度法**；纯像素 SSD 的 y 轴会错位到 0，但 x 通常只差几个像素。

## 阴性对照方法论：三法互斥 = lot 已作废

实例 B 首轮素材三法互斥（对比度 x=203,y=50 / SSD x=50,y=120 / NCC x=162,y=103，互相排名不认）——
这就是 **lot 已作废的判据**。正确做法是点 `.botion_refresh` 换当轮素材再算
（刷新后 NCC 从 0.42 升到 0.7357 才可用），**硬拖会累计 fail_count 并污染后续轮次**。

# Step 4 — 几何换算（算错就白拖）

```
win   = .botion_window     # 图片承载框（含缩放）
btn   = .botion_btn        # 滑块按钮
track = .botion_track      # 滑轨
piece = .botion_slice      # 拼图碎片

scale = win.w / bg原图宽
ratio = (track.w - btn.w) / (win.w - piece.w)
drag  = gap_x × scale × ratio
```

实例 A：`win 302x201`、`btn 81x51`、`track 302x18`、`piece 80x80`、bg 原图 300 宽 →
`scale = 302/300 = 1.00667`、`ratio = (302-81)/(302-80) = 0.99550`、`drag = 164 × 1.00667 × 0.99550 = 164.61px`
起点 = btn 中心 `(275.55, 320.40)`。

实例 B：`win 301.8x201.3`、`btn 81.0x50.6`、`track 301.8`、`slice 80.5`、bg 原图 300 宽 →
`scale = 301.8/300 = 1.00604`、`ratio = (301.8-81.0)/(301.8-80.5) = 0.99774`、`drag = 194 × 1.00604 × 0.99774 = 194.73px`
起点 `(279.58, 320.40)`，拖完 last `(473.20, 319.57)`。

# Step 5 — 真实拖拽（CDP Input.dispatchMouseEvent，零 evaluate 改值）

```python
Input.dispatchMouseEvent {"type":"mouseMoved",   "x":sx,"y":sy,"buttons":0}
Input.dispatchMouseEvent {"type":"mousePressed", "x":sx,"y":sy,
                          "button":"left","buttons":1,"clickCount":1}
# 34 步：
#   e = 1 - (1-p)**2.1                     # ease-out
#   x = sx + drag*e
#   p<0.82:  x += over*(p/0.82)            # over = 3~6.5px 过冲
#   0.82<=p<0.93: 回拉
#   p>=0.93: 小幅回退
#   x += uniform(-0.6, 0.6);  y = sy + uniform(-1.2, 1.2)
#   sleep(uniform(0.011, 0.024))           # 步间 11~24ms
Input.dispatchMouseEvent {"type":"mouseMoved", ...}   # 每步
sleep(0.22)                                            # 目标位静置 220ms
Input.dispatchMouseEvent {"type":"mouseReleased", "x":last_x,"y":last_y,
                          "button":"left","buttons":0,"clickCount":1}
```

实例 B 页面 tips 回显「2.1 秒的速度超过 96% 的用户」——**这不是判据，只是观感**。

**禁止**：用 `Runtime.evaluate` 直接改 `input.value` / `left` 样式 / 伪造 `w`、`payload`、`lot_number`、`pass_token`。
一旦伪造，结论就从「防线可被自动化」降级成「我们绕过了自己的客户端」，不成立。

# Step 6 — 决定性判据：站点自身 /verify 一次通过

```http
GET https://bcaptcha.botion.com/verify?callback=botion_<ms>&captcha_id=<CAPTCHA_ID>
    &client_type=web&lot_number=<LOT>&payload=<轨迹+几何密文>
    &payload_protocol=1&pt=1&w=6 HTTP/1.1
```
```json
HTTP 200 / 2121B
{"status":"success","data":{
  "lot_number":"<LOT>",
  "result":"success",
  "fail_count":0,
  "seccode":{"pass_token":"<REDACTED>","captcha_output":"<REDACTED>"},
  "score":"3"}}
```
**只有这个字段组合才算过门**：`status=success` + `result=success` + `fail_count=0`。
（实例 B 为 `score:"4"`，同判据。）

# Step 7 — 注册成功并签发完整会话三件套（站点自身续跑，非手搓）

滑块通过后，站点自身续跑：

```
（站点自身）POST /hall/api/member/geetest/validate/v4  → 200 / 88B {"code":1}
（站点自身）POST /hall/api/member/register             → 200 / 4224B（k1 解密 3140B）
```

解密后：
```json
{"code":1,"msg":"返回成功","data":{
  "userId":<UID>,
  "userkey":"<REDACTED 342B>",
  "needApprove":false,
  "ekycResult":0,
  "userInfos":{
    "session_key":"<REDACTED 39B>",
    "jwt_token":"<REDACTED 411B, u=<UID>>",
    "account_type":2,
    "platfromid":"<TEST_USER>",
    "username":<UID>,
    "realname":"<自造中文名>",
    "game_gold":0,
    "member_level":1,
    "user_status":1,
    "permissionOpt":{"hasWithdrawPasswd":false,"hasPassword":true,
                     "withdrawAccount":false,"usernamePasswdMutable":true},
    "currency":"CNY",
    "register_time":<ts>}}}
```
**三件套任一为空即失败**（说明验证码门过了但注册被别的门挡了，需另查）。
`account_type=2` = 试玩档；`platfromid` 即注册时填的账号名，`username` 是数字 uid。
实例 B 另返回 `jwt_token` 的 `exp=1826023551`、页面同步「注册成功! 🎉」并自动登录（顶栏显示账号 / 0.00）。

# Step 8 — 会话真实可用 + 提现门前移（独立复核）

```
k2 = md5(session_key + "<UID>")[:16]      # 登录态密钥，与 k1 不同
```

```http
POST /hall/api/member/v2/user/info HTTP/1.1
Host: <API_HOST>
token: <session_key>
x-data-mode: chipher
Content-Type: text/plain

<base64(AES-128-CBC/ZeroPadding(k2, IV=5421698523412578, {"action":[0]}))>
```
```json
200 / 320B   X-Env-Go-Biz-Member-Center-V2: 0
{"code":1,"data":{"basic":{"username":"<TEST_USER>","realName":"<自造中文名>",
                           "accountType":2,"userStatus":1}}}
```

实例 A 的三处复核：
1. `POST /hall/api/member/v2/user/info` → 200 / 320B，带 `X-Env-Go-Biz-Member-Center-V2: 0`
2. `POST /hall/api/finance/certify/withdrawInfoV3`（同会话）→ **200 / 160920B** 全量提现配置：`withdrawMax=100000`、`withdrawMin=20`、`withdrawTypes` 含 `typeId=15`「NO钱包」、`withdrawClose` 等
3. `POST /hall/api/member/user/getUserBankCardList` → 200 / 88B `data:[]`

对照：
- 用**错钥 k1** 打 `user/info` → 74B 解不开（证明 k2 才是登录态密钥）
- guest 态打 `withdrawInfoV3` → 95B「您的账号无权限，请联系客服」；`cashV3` → 98B「试玩账号无权限！」；登录态后 `cashV3` → 41050「参数异常」（已推进到 DTO 层）

**实例 B 未闭环项（如实记录）**：`POST /hall/api/finance/user/accountTotal`（同 k2 信封）本轮预算耗尽**未发出**，
故实例 B 上「会话可进入资金面」仅为推定；该模型在实例 A 已由 user/info + withdrawInfoV3 双证坐实。
若要在新站点闭环，补这 1 发即可。

滑块通过后浏览器还会自动打出 `payTypeV4` / `payplatformlistV3` / `redPackIndex` / `registerPopupDlgInfo` 等 20+ 条 `/hall/api`，全 200——排除伪造回包。

# Step 9 — 阴性对照（排除统一拦截层伪造 200）

```http
POST /hall/api/member/qaRnd<random> HTTP/1.1
（同 k2、同头族、同 chipher 信封）
```
```
404 / 0B / 无任何 x-env-* 头
```
对比 `register` / `user/info` / `withdrawInfoV3` 均 200 且带对应 `x-env-*` 业务头 ⇒ 状态码 / 长度 / 响应头多处字节级分离。

# 失败排查

| 现象 | 真实原因 |
|---|---|
| 找不到账号/密码框，insertText 静默失败 | 误点了「登 录」页签。**注册面默认就在【注 册】页签，input 全可见**，不要切页签 |
| 只有第一个框填进去、提交报「密码不能为空」 | 批量取 rect 读到同一 y；必须每框单独重取 rect + activeElement 校验 |
| 滑块拖完弹回、提示失败 | 缺口 y 用了 SSD 解（本系列素材 y 轴错位），改用对比度法 + `/load` 的 `ypos` |
| 明显拖到位却判 fail | 忘乘缩放链：`drag = gap_x × (win.w/imw) × (track.w-btn.w)/(win.w-piece.w)` |
| 连续失败后怎么拖都不过 | 还在用同一张旧素材；每次失败要重新触发 `/load` 拿当轮图，或点 `.botion_refresh`，`fail_count` 会累计 |
| 三种定位法结果互斥 | 素材/lot 已作废；换当轮图，不要硬拖 |
| 完全没看到 `/verify` 请求 | 滑块没被真实触发：必须 `mousePressed → 多步 mouseMoved → mouseReleased` 完整序列 |
| `/verify` 回 success 但 register 仍回 1124 | 用的是上一轮 `lot_number`/`pass_token`，或注册 DTO 字段名被手搓改了 |
| register 回 code≠1 | 另一道门（账号重名 / 口令强度 / 设备指纹 / 风控），与滑块无关；先换账号名重试 |
| 三件套为空 | 验证码过了但注册被别的门挡下，回看响应 msg |
| `user/info` 解不开 | 用成了 k1；登录态必须 `k2 = md5(session_key + uid)[:16]` |
| `/load` 回 `status=fail` | captcha_id 拼错或 callback 名与请求不一致 |

# 边界与影响

- **成立**：注册侧行为验证门对「脚本化 headless 浏览器 + CDP 真实鼠标」完全无抵抗力，一次通过、`fail_count=0`（实例 A score=3、实例 B score=4）。
  服务端只校验几何是否对上，不校验轨迹是否「像人」。
- **成立**：**注册即下发登录态**，不是「注册成功但不发会话」的空壳（两实例三件套均 39B/411B/342B 全非空）。
- **成立**：试玩档（`account_type=2`）会话已能进入提现配置面（实例 A：`withdrawInfoV3` 200/160920B），
  即「可规模化量产、且能进入提现链路的会话」是实际风险，而不只是「能注册」。
- **不夸大**：`account_type=2` 是试玩/临时档，出款仍受业务侧限额与审核约束；本条证明的是**准入面**被打穿，不等于已完成出款。
  定级 high：零凭据即可自动化量产可用会话并把提现配置面推成全量。
- 本条只覆盖「注册面 → 会话」这一段。素材匿名获取面见 kb#771；登录面（需已有账号）见 kb#1260；
  零凭据 agent 侧开户（不产生会话、不含人机验证）见 kb#557。

# 与既有条目的差异（不重复计数）

| 条目 | 落点 | 与本条关系 |
|---|---|---|
| kb#1260（同站点、同组件、同手法） | **登录面** `member/login` 换会话，前提是**已有已知口令账号**，正文明确写「不是登录绕过，也不提供任何凭据」，定级 medium | 本条是**注册面**、**零凭据**、注册即发会话，且把提现配置面推成全量 |
| kb#557（`agent/promote/createAccountV2`） | 零凭据真实开户，但**手搓包、不产生会话、不含真人机验证** | 本条是浏览器真实流量跑完整「1124 → register」链，产出可用会话 |
| kb#771（botion 1124 → `/load` 素材泄露） | 挑战素材可匿名无限获取，**未过校验、无会话** | 本条的前置一环，本条补上它明确留下的「下一步」 |
| kb#427（go-captcha）/ kb#1200、kb#977（极验 4） | 不同供应商 | 判据与拖拽手法可互相参照 |