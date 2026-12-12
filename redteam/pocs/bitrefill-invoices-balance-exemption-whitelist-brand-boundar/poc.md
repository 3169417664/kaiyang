# Bitrefill /v2/invoices 零元 balance 豁免白名单的真实品牌边界（具名阴性）

## 一句话结论

`payment_method=balance` + `auto_pay=true` 建票时，服务端对**余额为 0** 的账号放行的只有 **test / syldavia / affiliate 系**的测试商品；**7 个真实品牌预付卡 SKU 全部返回 `400 balance_too_low`**。所以「零余额直接建票拿真实品牌卡」这条路线在真实品牌面**不通（已证否）**，只在测试商品面成立（测试商品那条属另一条既有 finding 的同根因，不产生真实品牌交付物）。

## 前置条件

1. **3 把 Personal API Bearer**（KEY_A / KEY_B / KEY_C），所属账号余额均为 0 BTC。轮换使用是为了避免单 key 风控/限速把结果污染成假阴性。
2. **package_id 必须取目录原值**：来自 `GET https://api.bitrefill.com/v2/products/{product_id}` 的 `data.packages[].id`（或等价的前端目录快照），其中含**字面量 `<&>`**。写成 `&amp;` 会直接 `invalid_param`，是整个流程最常见的自伤点。
3. **节奏与信道**：每发间隔 ≥10~11s，`curl -sS --noproxy '*'` 直连（走代理/平台 mitm 会改写响应或触发 CF 429）。
4. **出口**：建议美国。非美出口在建票阶段可能先被 `country_block` 打掉，属假阴性。

## 复现步骤

### 0) key 存活性 + 余额自证（排除 401 / 额度噪声）

```bash
for K in "$KEY_A" "$KEY_B" "$KEY_C"; do
  curl -sS --noproxy '*' https://api.bitrefill.com/v2/accounts/balance \
    -H "Authorization: Bearer $K" -w '  [%{http_code} %{size_download}B]\n'
done
```

**判据**：三把全部 `200` 且 `{"data":{"balance":0,"currency":"BTC"}}`。这一步不做，后面的 400 无法排除「key 失效」或「余额其实不为 0」。

### 1) 真实品牌 SKU 逐发打点（每发换 SKU、轮换 key）

```bash
# 通用发射模板：把 PRODUCT / PKG 换成目录原值（含字面量 <&>）
curl -sS --noproxy '*' -X POST https://api.bitrefill.com/v2/invoices \
  -H "Authorization: Bearer $KEY_X" \
  -H 'Content-Type: application/json' \
  --data-binary '{"products":[{"product_id":"PRODUCT","package_id":"PRODUCT<&>VALUE","quantity":1}],"payment_method":"balance","auto_pay":true}' \
  -w '\n[%{http_code} %{size_download}B]\n'
```

**判据**：`400` + `error_code=balance_too_low`，且响应 `meta.products[].package_id` / `value` **原样回显请求值**。回显很重要：它证明 package_id 没有被服务端改写/降级成别的档位，这是一次真实的「该档位被余额门拦下」，而不是参数层报错。

### 1.1) 逐发实测记录（7 个真实品牌，全部 400）

| # | key | product_id | package_id | HTTP | LEN | error_code |
|---|---|---|---|---|---|---|
| 1 | KEY_A | perfectgift_plus-usa | `perfectgift_plus-usa<&>5` | 400 | 252 | balance_too_low（value 5） |
| 2 | KEY_B | 7-eleven-australia | `7-eleven-australia<&>10` | 400 | 250 | balance_too_low（value 10） |
| 3 | KEY_C | prepaid-physical-fuel-card | `prepaid-physical-fuel-card<&>200` | 400 | 268 | balance_too_low（value 200） |
| 4 | KEY_A | prepaid-mastercard-south-africa | `prepaid-mastercard-south-africa<&>200` | 400 | 278 | balance_too_low（value 200） |
| 5 | KEY_B | blue-prepaid-ecard-uae | `blue-prepaid-ecard-uae<&>50` | 400 | 258 | balance_too_low（value 50） |
| 6 | KEY_C | blue-prepaid-ecard-sa | `blue-prepaid-ecard-sa<&>50` | 400 | 256 | balance_too_low（value 50） |
| 7 | KEY_A | blue-gift-ae | `blue-gift-ae<&>50` | 400 | 238 | balance_too_low（value 50） |

覆盖形态：US 百货礼卡（PerfectGift）、AU 连锁便利店（7-Eleven）、ZA 实体油卡、ZA 预付 Mastercard、UAE/SA 预付 eCard、AE 百货礼卡 —— 均为**可交付真实面值的预付卡形态**，非测试/装饰商品。

### 2) 阳性对照（关键一步，缺这发结论作废）

同一通道、同一时期、同族 key 下，改用测试商品：

```bash
curl -sS --noproxy '*' -X POST https://api.bitrefill.com/v2/invoices \
  -H "Authorization: Bearer $KEY_B" \
  -H 'Content-Type: application/json' \
  --data-binary '{"products":[{"product_id":"delos-syldavia","package_id":"delos-syldavia<&>0.01","quantity":1}],"payment_method":"balance","auto_pay":true}'
```

**判据（实测）**：`200 / 824B`

- `invoice.id = 1375836c-9239-40d6-96cd-022bc9542e36`，`status = not_delivered`
- `payment.price = 14 sat`，`payment.method = balance`，`payment.status = unpaid`（创建瞬间）
- 同时生成 `order.id = 6af48418d441de48d1ad02a9`，`status = created`

这说明**零余额在这条通道上确实能建票**，7 条 400 是**按商品生效的具名拒绝**，不是整站被墙/限速/风控。

### 3) 二次显式 pay（证明已结算，不是待付）

```bash
curl -sS --noproxy '*' -X POST \
  https://api.bitrefill.com/v2/invoices/1375836c-9239-40d6-96cd-022bc9542e36/pay \
  -H "Authorization: Bearer $KEY_B" -H 'Content-Type: application/json' -d '{}'
```

**判据（实测）**：`400 / 180B`，`{"message":"Invoice already paid","error_code":"already_paid"}`。

即 `auto_pay=true` 在**创建阶段**就完成了 14 sat 结算，第二步显式 pay 是多余的。这条同时排除了「200 只是建了张待付空票」的误读。

## 结论边界（这张表能说什么、不能说什么）

**已确证**

- 零余额 + `payment_method=balance` 的真实品牌预付卡建票 → **稳定 400 `balance_too_low`**（7/7，跨 6 个品牌、5 个市场）。
- 同 key 同通道的 test 系 SKU 仍 `200` 且 `auto_pay` 自动结算 → 判据有鉴别力。
- 因此 **豁免白名单 = test / syldavia / affiliate 系，真实品牌不在名单内**。

**不能外推**

- 不能推到其它 `payment_method`（crypto / lightning / 卡支付）：本条只测了 `balance`。
- 不能推到其它端点：`/mcp` 的 `buy-products`、`/v2/accounts/deposit` 各有独立结论（见同产品其它条目），不要用本条代替。
- 本条不证明「任何余额不足都能绕过」，恰恰相反——它证明了这个门**真的在拦**。

## 失败时的常见原因

| 现象 | 原因 |
|---|---|
| `400 invalid_param` | package_id 写成 `&amp;`；或用了别的构建/已下架的档位原值 |
| `401` / `403` | Bearer 失效、非本人 key、或该 key 被停用 |
| `400 country_block` | 出口非 US（最常见假阴性） |
| `429` / CF 挑战页 | 发太快或出口被风控；≥10s 间隔 + 换 sid/出口 |
| 7 发与对照发**都**失败 | 通道维护或出口被墙 —— 此时**本条结论无效**，重跑 |
| 对照发也 `400 balance_too_low` | 放行名单已收缩/变更，需重新二分（真实品牌阴性结论仍成立） |

## 复用建议

打「礼品卡站零元/低价建票」这类轴时，**先做阳性对照，再下阴性结论**：

1. 先用一个已知会被放行的 SKU（测试商品、0.01 面额、sandbox 商品）证明「零余额在这条通道上确实能建票」；
2. 再用真实品牌 SKU 打同一个通道；
3. 只有「对照 200 + 目标 400」才构成具名阴性。只看到真实品牌 400 就断言「有余额门」是噪声级结论，因为整站被墙、key 失效、参数写错都会产生同样的 400 观感。

零元获卡方向在真实品牌面已证否，预算应转向其它面（订单状态机、支付回调、券/费用项、交付物读取控制）。