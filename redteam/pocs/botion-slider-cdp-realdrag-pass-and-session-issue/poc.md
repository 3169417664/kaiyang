# 结论

botion 滑块（`bcaptcha.botion.com`，`captcha_type=slide`，`payload_protocol=1`）对「脚本化 headless Chromium + CDP 真实鼠标事件」**没有任何抵抗**：
一次真实拖拽即被服务端判 `result=success` / `fail_count=0` / `score=2`，随后站点自身提交 `/hall/api/member/login` 并下发
`session_key` / `jwt_token` / `userkey` 三件套。全程 **0 次** `Runtime.evaluate` 改滑块值，未伪造 `w` / `lot_number` / `pass_token` / 轨迹，
`w` 与 `payload` 均由站点自身 `botion.js` 生成报送。

> **与 kb#771 的关系**：kb#771 只走通「1124 → 匿名向 /load 换素材」，并明确写「未通过任何一次滑块校验、未取得任何会话，
> 服务端是否校验通过产物与本轮绑定是下一步该测的点」。**本条就是那一步的收口**：答案是不校验轨迹形态，只校验几何是否对上。
> 两条不重复，本条是 kb#771 的下一环。

# 适用面

任何用 botion 滑块（`bcaptcha.botion.com/load` + `payload_protocol=1`）做登录/注册/提现前置门的站点。
判定强度只看一件事：**站点自身发出的 `/verify` 是否回 `result=success`**。回 success 就说明这道门已被自动化穿过。

# 前置条件

1. 一个**已知口令的自有账号**（本条不涉及撞库，只是证明「门可被自动穿过」；账号来源另算）。
2. headless Chromium 可跑 + 能直连 CDP：`--headless=new --no-sandbox --remote-debugging-port=9533 --ignore-certificate-errors --no-proxy-server`。
3. 裸 WebSocket CDP 客户端（约 90 行，手写帧即可；不必依赖 playwright/selenium）。参考实现见 work 目录 `cdpx.py`。
4. python3 + numpy + Pillow（缺口定位）。
5. 直连目标与 `bcaptcha.botion.com` / `static.botion.com`，不要走会改 TLS 指纹或注入页面的代理。

# Step 0 — 取 guest staticToken，派生解密密钥 k1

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
k1 = md5(GUEST_TOKEN + md5(GUEST_TOKEN)).hexdigest()[2:18]   # 16 个 hex 字符，直接作 16 字节 ASCII 密钥
信封：AES-128-CBC / ZeroPadding / IV = "5421698523412578"（16 ASCII）
```
> `GUEST_TOKEN` 只是密钥材料，**不参与鉴权**；它同时硬编码在前端 bundle 里，跨会话不变。

# Step 1 — 打开登录弹窗并【点进「登 录」页签】（历史最大卡点）

```
CDP Page.navigate  https://<MAIN_HOST>/
CDP Input.dispatchMouseEvent  点击顶部「登 录 注 册」
CDP Input.dispatchMouseEvent  点击弹窗内 .ui-tabs『登 录』页签      ← 不做这一步，账号/密码框永远不可见
CDP Input.dispatchMouseEvent  点击「请输入账号」框 → Input.insertText <TEST_USER>
CDP Input.dispatchMouseEvent  点击「请输入登录密码」框 → Input.insertText <TEST_PASS>
```
**判据**：`document.elementFromPoint(cx,cy) === input` 且 `input.value` 已被回填。
**说明**：登录弹窗默认停在【注 册】页签。此前多轮 login 流程跑不通的唯一原因就是漏了页签点击 —— 在不可见的 input 上 insertText 会静默失败。

# Step 2 — 触发当轮挑战，抓 /load（拒绝复用旧素材）

点「登 录」按钮后，站点自身加载 `bcaptcha.js` 并发出：

```http
GET https://bcaptcha.botion.com/load?captcha_id=<CAPTCHA_ID>&challenge=<uuid>&client_type=web&lang=zho&callback=botion_<ms>
```
```json
200 {"status":"success","data":{
  "lot_number":"<LOT>",
  "captcha_type":"slide",
  "ypos":50,
  "bg":"pictures/v4_pic/slide_2021_07_14/summer4/bg/<hash>.png",
  "slice":"pictures/v4_pic/slide_2021_07_14/summer4/slide/<hash>.png",
  "process_token":"<PT>",
  "payload":"AgFD8gWU...",
  "payload_protocol":1,
  "pow_detail":{"bits":0}
}}
```
素材 URL 拼 `https://static.botion.com/` + 相对路径即可下载（bg 300x200，slice 80x80）。
**必须用当轮素材**：旧 lot 已作废，用旧图必失败且会累计 `fail_count`。

# Step 3 — 缺口定位（对比度法有效，纯 SSD 在本系列素材上 y 轴跑偏）

```python
# a) mask：slice 的 alpha > 128
mask = np.array(Image.open(slice_png).convert("RGBA"))[:, :, 3] > 128
# b) 6px 膨胀环
dil  = np.array(Image.fromarray((mask*255).astype("uint8"), "L").filter(ImageFilter.MaxFilter(size=13))) > 128
ring = dil & (~mask)
# c) 对比度法：最大化 |luma(patch[mask]).mean() - luma(patch[ring]).mean()|
luma = lambda a: a[...,0]*0.299 + a[...,1]*0.587 + a[...,2]*0.114
best = max(((abs(luma(bg[y:y+80, x:x+80])[mask].mean() - luma(bg[y:y+80, x:x+80])[ring].mean()), x, y)
             for y in range(0, 200-80+1) for x in range(0, 300-80+1)), key=lambda t: t[0])
# d) y 最终以 /load 的 ypos 为基准，在 ypos±3 带内取对比度最优
```
**实测对照（本案同一素材）**：

| 方法 | 解 | 结论 |
|---|---|---|
| 对比度法 | x=192 y=48（score 68.8，inside 86.5 / ring 155.3），top5 全在 x=191~193 / y=48~49 | 采用 |
| 纯 SSD（RGB，mask 内） | x=199 y=120（diff_x=-7） | **y 轴跑偏，不能单独用** |

> 可直接复用的判据：**botion summer4 系列素材必须用「alpha 掩膜内均值 vs 膨胀环均值」的对比度法；纯像素 SSD 会在 y 轴上错位，
> 但 x 通常只差几个像素，可作交叉校验。** 若两法冲突，以对比度法 + `ypos` 为准。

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
本案：`win 302x201`、`btn 81x51`、`track 302x18`、`piece 80x80`、300 宽原图 →
`scale=1.00667`、`ratio=0.99550`、`drag = 192 × 1.00667 × 0.99550 = 192.41px`（实移 192.11px，服务端接受）。

# Step 5 — 真实拖拽（CDP Input.dispatchMouseEvent）

起始点：`btn` 中心偏内（示例 `(275.45, 323.05)`）。

```python
Input.dispatchMouseEvent {"type":"mouseMoved",   "x":sx,"y":sy,"buttons":0}
Input.dispatchMouseEvent {"type":"mousePressed", "x":sx,"y":sy,"button":"left","buttons":1,"clickCount":1}
# 34 步：
#   e = 1 - (1-p)**2.1                     # ease-out
#   x = sx + drag*e
#   p<0.82: x += over*(p/0.82)             # over = 3~6.5px 过冲
#   0.82<=p<0.93: 回拉
#   p>=0.93: 小幅回退 0.6~1.6px
#   x += uniform(-0.6, 0.6);  y = sy + uniform(-1.2, 1.2)
#   sleep(uniform(0.011, 0.024))
Input.dispatchMouseEvent {"type":"mouseMoved", ...}   # 每步
sleep(0.22)                                            # 目标位静置
Input.dispatchMouseEvent {"type":"mouseReleased","x":last_x,"y":last_y,"button":"left","buttons":0,"clickCount":1}
```

**禁止**：用 `Runtime.evaluate` 直接改 `input.value` / `left` 样式 / 伪造 `w`、`payload`、`lot_number`、`pass_token`。
一旦伪造，结论就从「防线可被自动化」降级成「我们绕过了自己的客户端」，不成立。

# Step 6 — 决定性判据：站点自身 /verify 回 success

```http
GET https://bcaptcha.botion.com/verify?callback=botion_<ms>&captcha_id=<CAPTCHA_ID>&client_type=web
    &lot_number=<LOT>&payload=<轨迹+几何密文>&process_token=<PT>&payload_protocol=1&pt=1&w=6
```
```json
HTTP 200
{"status":"success","data":{
  "lot_number":"<LOT>","result":"success","fail_count":0,
  "seccode":{"pass_token":"<PASS_TOKEN>","gen_time":"<ts>","captcha_output":"..."},
  "score":"2"}}
```
**只有这个字段组合才算过门**：`status=success` + `result=success` + `fail_count=0`。
页面 tips 文案、滑块是否跟着动、`w` 是否发出——都**不是**判据。

# Step 7 — 换会话并证明会话真实可用

```http
POST /hall/api/member/login HTTP/1.1
Host: <API_HOST>
siteCode: <sc>
currency: CNY
x-data-mode: chipher
Content-Type: text/plain

{"encryptString":"<AES-128-CBC/ZeroPadding/IV=5421698523412578, key=k1 加密的登录 DTO>"}
```
解密后判据：
```json
{"code":1,"msg":"返回成功","data":{
  "session_key":"<REDACTED 39B>","jwt_token":"<REDACTED 315B>","userkey":"<REDACTED 342B>",
  "account_type":2,"platfromid":"<TEST_USER>","username":<uid>,"currency":"CNY","user_status":1}}
```
**三件套任一为空即失败**（说明验证码门过了但登录被别的门挡了，需另查）。
会话可用性复核：用 `session_key` 打 1~2 个业务只读接口（如 `/hall/api/finance/pay/payTypeV4`、`/hall/api/finance/pay/payplatformlistV3`），
返回 200 且有实际体量（本案 14272B / 5027B）即证明是真实会话而非伪造回包。

# 失败排查

| 现象 | 真实原因 |
|---|---|
| `insertText` 后 input 仍为空 / 找不到账号框 | 弹窗停在【注 册】页签，必须先点 `.ui-tabs` 的「登 录」页签 |
| 滑块拖完弹回、tips 提示失败 | 缺口 y 用了 SSD 解（本系列素材 y 轴跑偏），改用对比度法 + `/load` 的 `ypos` |
| 明显拖到位却判 fail | 忘乘缩放链：`drag = gap_x × (win.w/imw) × (track.w-btn.w)/(win.w-piece.w)` |
| 连续失败后怎么拖都不过 | 还在用同一张旧素材；每次失败要重新触发 `/load` 拿当轮图，且 `fail_count` 会累计 |
| 完全没看到 `/verify` 请求 | 滑块没被真实触发：必须 `mousePressed → 多步 mouseMoved → mouseReleased` 完整序列 |
| `/verify` 回 success 但登录 code≠1 | 这是另一道门（口令错/风控/设备指纹），与滑块无关 |
| `/load` 回 `status=fail` | captcha_id 拼错或 callback 名与请求不一致 |

# 边界与影响

- **成立**：验证码防线对「脚本化 headless 浏览器 + CDP 真实鼠标」完全无抵抗力，一次通过、`fail_count=0`、`score=2`。
  滑块形态未对轨迹做有效拦截，服务端只校验几何是否对上，不校验轨迹是否"像人"。
- **不成立（别夸大）**：这**不是**登录绕过，也不提供任何凭据。它只是把「验证码门」从登录链路上移除，
  使后续的凭据强度验证 / 会话取得 / 资金链路验证可以全自动跑。定级 medium：无凭据无法直接进来，但一旦有弱口令/泄露口令，
  自动化成本降为 0（无任何人工介入）。
- **附带发现**：该站点自身会把 `session_key` 以**明文 query 参数**外发
  （`GET /hall/api/finance/maxChargeRate?siteCode=<sc>&token=<session_key>&currency=CNY&...`），
  会话凭据会落地在代理日志 / Referer / 浏览器历史中，值得单列。
- 本条只覆盖「有账号 + 验证码门」这一段；「零凭据开户」见 kb#534，「零凭据绑卡」见 kb#902，
  「素材匿名获取面」见 kb#771。

# 与既有条目的差异

| 条目 | 落点 | 与本条关系 |
|---|---|---|
| kb#771（botion 1124 → /load 素材泄露） | 挑战素材可匿名无限获取，**未过校验、无会话** | 本条的前置一环，本条补上它明确留下的"下一步" |
| kb#427（go-captcha） | 不同组件（自研 drag） | 无重叠 |
| kb#1200（极验 4 + GeeGuard） | 不同供应商 | 打法和判据可互相参照 |