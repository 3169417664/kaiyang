# RefillArena /en/redeem/{order_id}：静态演示数据冒充订单详情（并更正一条 critical 误报）

## 一句话结论
`GET /en/redeem/{order_id}` **不查询数据库**。它只把路径里的 `order_id` 拿去查一张**打包在公开 JS chunk 里的 3 条演示订单字典**，命中就把写死的卡号渲染进 HTML。因此「零鉴权读取他人已交付券码」是**误报**：页面吐出的卡号在任何访问者都能下载的静态 JS 里明文存在，与数据库无关。真实缺陷仅是**展示层用静态演示数据冒充任意订单详情**（误导性），定级 low。

> 这条的首要用途是**防止重复踩坑**：同一站点上若再出现「redeem 页面直出卡码」，先按下面的判据验证是不是同一套演示数据，不要直接记 critical。

## 前置条件
- 零账号 / 零 Cookie / 零 Authorization，公网可达即可。
- curl 一律 `--noproxy '*'` 直连（本机 mitm 代理会改写体积与正文，是最常见假阴性来源）。
- 无需 UA/Referer/Origin。

## 复现（三步，可直接照抄）

```bash
B=https://refillarena.com
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'

# ── ① 证据 A：公开 chunk 里就有三条演示订单 + 卡号（决定性）
curl -sS --noproxy '*' -A "$UA" -o chunk.js -w 'chunk %{http_code} %{size_download}\n' \
  "$B/_next/static/chunks/app/%5Blang%5D/redeem/%5Borderid%5D/page-2e52ef5453df2726.js"
# 期望：200 / 11719 B / md5 95504fc5eed8a9b8caf173050db6bae7
grep -oE '"(676CA7E8|ABEBC407|A3785018)"' chunk.js | sort | uniq -c
grep -oE 'cardCodes:\[[^]]{0,120}\]' chunk.js
python3 - <<'PY'
import re
c=open('chunk.js',encoding='utf-8',errors='ignore').read()
print('network calls:', bool(re.search(r'fetch\(|axios|XMLHttpRequest|/api/', c)))   # 期望 False
print('demo keys     :', re.findall(r'(?:^\{|,)([0-9A-F]{8}):\{order_id', c))          # 三条
PY
# 期望明文含：cardCodes:[{code:"90641730776240",pin:null,serial:"4052212670",...}]
#            cardCodes:[{code:"86568145431290",...}] ×2

# ── ② 证据 B：数据库文档与页面字段逐项矛盾（证明页面没按 DB 渲染）
curl -sS --noproxy '*' -A "$UA" "$B/api/orders/676CA7E8" -w '\napi %{http_code} %{size_download}\n'
# 期望 200/797B：payment_gateway="android app"、createdAt="2024-08-13T15:56:38.198Z"、
#                order_description="1x of Razer Gold Global 500 USD"
#                键集合里 **没有** products / cardCodes / client_email
# 而 chunk 里同一单是：payment_gateway:"Credit Card"、createdAt:"2024-08-13T15:08:04Z"、
#                order_description:"Razer Gold Purchase"、带 products[].cardCodes[]

# ── ③ 证据 C：页面只吐静态字典里的数据
curl -sS --noproxy '*' -A "$UA" -o page.html -w 'page %{http_code} %{size_download}\n' \
  "$B/en/redeem/676CA7E8"
# 期望 200 / 242301B，正文：Order ID: 676CA7E8 | Email: congratulations.shopee@gmail.com
#   | Order Date: 8/13/2024 | Amount Paid: $510 | Razer Gold Global USD | Gift Card | 500 USD
#   | Card Code: 90641730776240 | Serial Number: 4052212670
for s in requestId termsAcceptance 'android app' 2024-08-13T15:56:38 RAZER-500 'Razer Gold Purchase'; do
  printf '%-24s %s\n' "$s" "$(grep -o "$s" page.html | wc -l)"; done   # 全部 0

# ── ④ 证据 D：只有字典里的 3 个单号出码，其余一律 Not Found
for ID in ABEBC407 A3785018 C935FE09 00000000 12345678; do
  curl -sS --noproxy '*' -A "$UA" -o "p_$ID.html" -w "$ID %{http_code}/%{size_download} " "$B/en/redeem/$ID"
  echo "CardCode=$(grep -c 'Card Code' p_$ID.html) NotFound=$(grep -c 'Order Not Found' p_$ID.html)"
done
# 实测：ABEBC407 / A3785018 → 200/2415xx，CardCode=1
#       C935FE09 / 00000000 / 12345678 → 200/237527，CardCode=0，NotFound=1
```

## 判据（必须同时成立）
1. **卡号在公开静态资源中明文存在**：同一串（本次 `90641730776240` / `4052212670` / `86568145431290`）能在 `/_next/static/chunks/app/[lang]/redeem/[orderid]/page-*.js` 里直接 grep 到，且该 chunk **零网络调用**（无 `fetch/axios/XHR//api/`）。→ 页面数据源是静态字典，不是服务端查库。
2. **页面字段与 DB 文档矛盾**：`payment_gateway`（Credit Card vs android app）、`createdAt`（15:08:04Z vs 15:56:38Z）、`order_description`（"Razer Gold Purchase" vs "1x of Razer Gold Global 500 USD"）、有无 `products[].cardCodes`——任一矛盾即证明页面未读 DB。
3. **命中集合恰好等于字典键集合**：只有 3 个固定单号出码，其余所有单号（含 DB 里真实存在的 pending 单 `C935FE09`）一律 `Order Not Found`；四份未命中页归一化后 md5 相同（本项目实测 `a1479f8f6329e814d4c02a034e235c32`）。
4. **页面 HTML 里不含 DB 独有字段**：`_id`、`requestId`、`termsAcceptance`、`android app`、真实 `createdAt` 计数均为 0。

四条同时成立 ⇒ 这是**静态演示数据渲染**，不是 IDOR、不是凭证泄露。反之，若某单号能在 chunk 里找不到却在页面出码，或 DB 字段与页面一致，才回到「服务端查库直出」的判定路径。

## 常见失败原因 / 假阴性来源
- **只对比「页面 http 200 + 有 Card Code」就下结论**：核心判据是「卡号是否在公开 chunk 中」和「是否按 DB 渲染」，缺一不可。
- **漏抓 chunk**：chunk 名带 hash（`page-2e52ef5453df2726.js`），要从页面 HTML 的 `<script src>` 现取，别抄死值；路径里的 `[lang]` / `[orderid]` 必须 URL 编码为 `%5Blang%5D` / `%5Borderid%5D`。
- **拿 pending 单当阴性对照却以为「已修复」**：本缺陷与订单状态无关，任何非字典内单号都是 `Order Not Found`（HTTP 仍 200，软 404，约 237.5KB），要看正文。
- **大小写/长度**：字典键是 8 位大写 hex；小写或 7/9 位都不命中。
- **走代理**：体积/正文会被改写，`--noproxy '*'` 必加。
- **误把 `congratulations.shopee@gmail.com` 当真实买家 PII**：它同样写死在 chunk 里（演示数据），不是从 DB 读出的客户信息；报告时不要当泄露 PII 计分。

## 影响与定位
- **真实缺陷**：展示层用硬编码演示数据冒充「任意订单详情」，任何访问者输入命中的 3 个单号都会看到看似真实的已交付订单与卡号 → **误导性/社会工程风险**（可被用来伪造「已购凭证」截图），但**不构成**凭证泄露、不构成越权读取。
- **更正记录**：此前的 critical「零鉴权 SSR 直出他人已交付券码」结论应作废——卡号来源是公开可下载的静态 chunk，非服务端数据；同一批 3 个单号的卡号对全网可见，但那是开发者自己提交进前端的演示数据。
- **对获卡轴的结论**：该路径**不能**取到任何真实在售礼品卡券码，不构成获卡通道。

## 修复要点（验证时判断是否已修）
- 删除 chunk 内的演示订单字典与演示卡号；`redeem` 页改为**服务端查库 + 归属校验**，或使用独立、一次性、带签名的 redeem token。
- 修复后的判据：非字典单号仍 `Order Not Found`（现状不变），但**页面字段与 `/api/orders/{id}` 一致**、且页面 HTML 中不再出现硬编码卡号。

## 关联
- `refillarena-orders-orderid-unauth-idor-full-object`：`/api/orders/{id}` 的真实越权面（该接口**没有**卡码字段）。
- `refillarena-orders-nowpayments-zero-auth-create-email-owned` / `refillarena-email-literal-as-identity-key-order-ownership-re`：同站真实下单/归属面。