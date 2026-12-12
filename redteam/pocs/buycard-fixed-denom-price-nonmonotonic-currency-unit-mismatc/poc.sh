# buycard.vip 档位表定价异常：fixed 型价格非单调 + currency/face_value 单位错配

## 0. 前置
- 零账号 / 零 Cookie / 零 Nonce，纯匿名只读；本接口不需要 Turnstile。
- 出口必须能拿到干净 200（Cloudflare 边缘）：先做阳性对照
  `curl -sk -m 20 "https://buycard.vip/wp-links-opml.php" -o /dev/null -w '%{http_code} %{size_download}\n'`，期望 `200 186`。
  返回 403 `Attention Required` = 出口被 CF 拦，样本作废，换出口重来（本环境走 socks5h 127.0.0.1:17890 / ALL_PROXY）。
- 路径形态：必须用 `/?rest_route=/buycard-vp/v1/products/<id>`；`/wp-json/...` 常被 CF 打 520。
- 串行间隔 ≥3~4s。

## 1. 单商品取证（两条命令定生死）
```bash
T='https://buycard.vip'
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
curl -sk -A "$UA" "$T/?rest_route=/buycard-vp/v1/products/16795" -o p16795.json -w '%{http_code} %{size_download}\n'
curl -sk -A "$UA" "$T/?rest_route=/buycard-vp/v1/products/9764"  -o p9764.json  -w '%{http_code} %{size_download}\n'
python3 - <<'EOF'
import json
for f in ['p16795.json','p9764.json']:
    d=json.load(open(f))['data']
    print(f, 'currency=', d['currency'], 'type=', d['denominations']['type'])
    for v in d['denominations']['values']:
        print('   face=', v['face_value'], 'price=', v['price'], 'cost=', v.get('cost'), 'label=', v.get('label'))
EOF
```

判据（两条同时成立即命中）：
1. **单位错配**：16795 → HTTP 200 / 约 3647B；`data.currency="USD"`，`denominations.type="fixed"`，`values[0]={face_value:10000,label:"Gash Card Taiwan 10000 Points",price:311.37,cost:311.37}`。currency 声称 USD，而 face_value=10000 实际是「GASH 点数」，不是 10000 美元。
2. **价格非单调**：9764 → HTTP 200 / 约 4467B；`values` 中 `face_value=49000` 的 `price=2.88` 紧随 `face_value=50000` 的 `price=2.76`——高一档面额反而便宜 0.12。

## 2. 全量扫描（判断是孤例还是普遍）
对目录内商品逐个拉 detail，只取 `denominations.type=="fixed"`：
- 按 `face_value` 升序排序；
- 逐对检查 `price[i+1] >= price[i]`，记录所有反序点；
- 输出 `(product_id, index, face_i, price_i, face_{i+1}, price_{i+1}, label)`。
判据：
- 反序计数 = 0 → 该维度假阴性，换方向（range 型 step、优惠券、订单状态机等）。
- 反序计数 ≥1 → 成立。本次基线：71 个 fixed 商品 / 397 个档位，仅 9764 一处倒序。

## 3. 定级判据（避免过度宣称）
- 先把 `face_value` 按 label 判单位（Points / IDR / USD）折算成真实面额，**不要**直接 face_value×汇率。
- 计算两档的经济收益差：本次差 0.12 USD；按 2026-11-11 IDR 汇率 18175 折算，两档收益差约 0.01 USD → 无可兑现套利空间，定 low（定价/基线质量问题）。
- 16795 档 `cost≡price=311.37`，未形成负毛利。只有当某档 `cost < price` 或能实际以低价档换到高档交付物时，才按业务逻辑漏洞升级。

## 4. 常见失败原因
- 403 `Attention Required`：出口被 Cloudflare 拦，换出口；拿不到干净 200 时所有结论作废。
- 520：用了 `/wp-json/` 形态，改成 `/?rest_route=`。
- 200 但返回 HTML 挑战页：出口半通，先跑 `/wp-links-opml.php` 自证。
- 只看 `/wc/store/v1/products` 列表：列表不含 denominations 明细，必须打 `/buycard-vp/v1/products/{id}` detail。
- 把 face_value 当美元：会算出 +3111% 之类的假毛利/假面额差值，这是本条最常见的分析陷阱。

## 5. 与同站其它定价问题的边界
- 本条是 **fixed 型档位表价格非单调 + currency 语义错配**，属定价基线污染；
- 与 range 型 `step` 未归一化导致的「付 5.5 得 USD 6 面额」不是同一问题（后者是可少付的实际价差）；
- 与「零总价下单」阴性结论（face_min 校验、全目录最低成交价 >0）也不冲突，不要混用。