# hsagamestore /api/social/buy USD 分支计价口径错配 → 价格预言机（low, business-logic）

来源：task#175 / finding_id=2570（verdict=verified, status=confirmed）。工件：`i97235/{m1.py,m1.json,probe1.json,calc.py,bundle.js,lazy.js}`。

## 1. 一句话结论
服务端 `POST /api/social/buy`（currency=usd）按 **tiered(base_per_1k) → Ks 整数 ceil** 算 due，并在失败回执里**原样回吐应扣额**；
前端余额门却把同一个 price 除以 `hsaRate()`（缺省 4300）转成美元浮点再比较。两侧相差约 **4300 倍**口径，
所以出现「前端放行、服务端拒绝」的 UX 反相。**不产出 due=0 / 不建单 / 不可获卡**，但 due 值本身是精确的 1 Ks 分辨率价格预言机。

## 2. 前端源码证据（live bundle，均已落盘）
`web2.lazy.*.js` / `web2.app.*.js` 中 `sbmCalc` + `doOrder`：

```js
var rate=parseInt(sbmSelected.price)||0;
var price = (typeof window.sbmTieredPrice==="function") ? window.sbmTieredPrice(sbmSelected, qty)
                                                        : Math.ceil((rate/1000)*qty);
...
var _sbmCur = (typeof window.hsaCur==="function" ? window.hsaCur() : "mmk");
if(_sbmCur==="usd"){
  var _rate = (typeof window.hsaRate==="function" ? window.hsaRate() : 4300);
  var _needUsd = Math.round((price/_rate)*100)/100;          // price 是 Ks，_needUsd 是 USD
  if(Number(window.MY_USD_BALANCE||0) < _needUsd){
    sbmToast("USD လက်ကျန်ငွေ မလုံလောက်ပါ (လိုအပ်ငွေ: $"+...);   // 前端只吐 $0.00x
    return;
  }
}
fetch(apiBase()+"/api/social/buy",{ ... body: JSON.stringify({
  user_id: uid(), username:"WebUser", service_id:String(sbmSelected.id),
  link, quantity:qty, service_name:sbmSelected.name, provider, currency: _sbmCur }) ...
```

余额来源：
```js
window.MY_USD_BALANCE = data.usd_balance || 0;   // GET /api/app/profile/<uid>
window.MY_MMK_BALANCE = data.balance     || 0;
```

`tiered` 判据来自目录端点（`/api/social/rec/<cat>`）的字段：`base_per_1k` / `price` / `tiered:true` / `min` / `max` / `rate_usd`。
服务端实际按 `base_per_1k` 分层（不是按 `price`），分层倍率实测可用 2.00 → 1.70 → 1.55 → 1.45 的四档 ceil 复现。

## 3. 实测（m1.json，五发）
账号 uid=313394324，`GET /api/me/ban` → 200/16B `{"banned":false}`，`balance=0` `usd_balance=0`。

| # | 请求要点 | 响应 | 判读 |
|---|---|---|---|
| 1 | service 6291, qty 100, usd | 200/129B md5=43305fa4df59 `{"success":false,"message":"လက်ကျန်ငွေမလုံလောက်ပါ (လိုအပ်ငွေ: 4 Ks)"}` | due=4=ceil(19/1000*100*2.0) → 走 tiered+base_per_1k；按 price=27 直读应为 3、按 USD 千倍低估应为 1，双双证否 |
| 2 | service 22136, qty 101, usd | md5=d0b12f399aa1 `(လိုအပ်ငွေ: 2 Ks)` | due=2=ceil(5/1000*101*2.0)=ceil(1.01) → 无 qty 截断/整百归一 |
| 3 | service 22136, qty 100, usd | md5=dc816604b294 `(လိုအပ်ငွေ: 1 Ks)` | 下界=1 Ks，压不到 0 |
| 4 | service 6291, qty 100, **mmk** | 200/55B md5=f1777bed4f67 `{"success":false,"message":"❌ Insufficient Balance!"}` | currency 分支真实存在；mmk 不吐数字 |
| 5 | service 6291, qty 5p0 vs qty 5 | 同 md5 | qty 解析稳定 |

复算脚本（本地，不需要目标）：
```python
import math
def tiered(bp1k, qty):
    q=int(qty)
    base=(float(bp1k)/1000.0)*q
    for lim,mult in [(500,2.00),(1500,1.70),(3000,1.55),(float('inf'),1.45)]:
        sell=base*mult
        if sell<=lim: return math.ceil(sell)
```
- 6291: base_per_1k=19, price=27, min 5 → qty 100 ⇒ 4
- 22136: base_per_1k=5, price=8, min 100 → qty 100 ⇒ 1；qty 101 ⇒ 2

## 4. 可复用请求（curl）
```bash
BASE=https://hsagamestore.com
# 0) 现取 key（随构建轮换，禁止抄死值）
JS=$(curl -sS -4 --noproxy '*' -A "$ARTEX_UA" "$BASE/" | grep -oE '/simg/[^"]*web2\.app\.[0-9a-f]+\.js' | head -1)
curl -sS -4 --noproxy '*' "$BASE$JS" -o app.js && K=$(grep -oE '[0-9a-f]{64}' app.js | head -1)
# 1) 会话自检
curl -sS -4 --noproxy '*' "$BASE/api/me/ban" -H "X-API-Key: $K" -H "Authorization: Bearer <TOKEN>"
# 2) 价格预言机（一发一个数据点）
curl -sS -4 --noproxy '*' -X POST "$BASE/api/social/buy" \
  -H "X-API-Key: $K" -H "Authorization: Bearer <TOKEN>" -H 'Content-Type: application/json' \
  -d '{"user_id":"<token.sub>","username":"WebUser","service_id":"22136","link":"https://instagram.com/<handle>","quantity":101,"service_name":"<目录名>","provider":"peakerr","currency":"usd"}'
```
Python 等价（本任务实际用法）：`socket.getaddrinfo` 锁 `AF_INET`、`requests.Session(trust_env=False)`、`proxies={}`、`UA=$ARTEX_UA`。

## 5. 判据与常见假阴性
- `403/108B md5=e4d368b5f808「User ID မကိုက်ညီပါ」` → body `user_id` 必须严格等于 JWT.sub（归属闸在位）。
- `422/170B` → 缺字段（含省略 user_id）。
- nginx HTML `403/162B` 或 `TLS EOF` → 出口 IP 被封，必须 IPv4 直连。
- 只拿到 `❌ Insufficient Balance!` → 用了 `currency=mmk`，改 `usd` 才吐数字。
- 期待「建单 / 扣款」即误判：due 恒 ≥1，本条是信息面（成本结构），不是获卡通道。

## 6. 影响与定性
- 严重度 low：无资金损失、无订单、无越权；仅定价口径不一致 + 成本信息泄露。
- 可利用面：无成本枚举 `service_id × quantity` 的真实 Ks 成本曲线（1 Ks 分辨率），反推上游 provider（peakerr 等）报价与站点加价率。
- 已同步证否的方向：`currency` 切换、qty 边界（1/5/100/101）、极低价 service 均无法把 due 压到 0。