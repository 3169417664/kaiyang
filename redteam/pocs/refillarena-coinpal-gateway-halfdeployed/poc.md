# RefillArena CoinPal 支付通道「半上线」判定（静态路由在位 + provider 未配置）

> 环境占位：`B=https://<target>`。实测实例为 Next.js + NextAuth + MongoDB 的礼品卡电商。
> 结论形态：同一份**合法**下单体在健康通道全部 200，唯独目标通道恒 500；回调侧在验签之前就返回通道未启用文案。

## 一、前置条件

1. 一个**真实在售** productId（24 位 hex，从商品页或前端 bundle 取，不能瞎编）。
2. `curl --noproxy '*'` 直连（本机 mitm 代理会改写 500/200 形态，是最常见假阴性来源）；如有 :443 与 :3000 双入口，两边各打一次。
3. 先跑**健康通道对照**（nowpayments / mix / paydify / kucoin 任一），确认下单体本身合法 —— 没有这个对照，500 无法归因。

## 二、复现步骤（差分三连）

### 1) 主判据：同一 body 打目标通道 + 健康通道

```bash
B=https://<target>
J='Content-Type: application/json'
BODY='{"email":"probe1234@example.com","affiliateCode":null,"referrer":"direct","region":"WW","promoCode":null,"storeCreditUsd":0,"acceptedTerms":true,"termsVersion":"v1","cartItems":[{"productId":"66215f8fa7fd7a887daf3604","productValue":"100 +10 Diamonds","productQuantity":1,"productType":"fixed","amount":null}]}'

curl -sS --noproxy '*' -o /tmp/coinpal.body -w '%{http_code} %{size_download}\n' \
  -X POST "$B/api/orders/coinpal" -H "$J" --data "$BODY"
# 期望：500  {"message":"Backend error occurred."}

curl -sS --noproxy '*' -o /tmp/now.body -w '%{http_code} %{size_download}\n' \
  -X POST "$B/api/orders/nowpayments" -H "$J" --data "$BODY"
# 期望：200，body 含 payment_link
```

判据（缺一不可）：
- coinpal 恒 500 且文案固定为通用 `Backend error occurred.`（不是业务校验文案）；
- 同 body 在 nowpayments/mix/paydify/kucoin 全部 200 且返回 `payment_link`；
- 换 21 种 body 编码形态（JSON / form / 空体 / 单字段增删）响应逐字节不变 —— 说明不是参数问题，而是 handler 内部恒定抛错。

### 2) 辅助判据：静态路由 vs 动态订单路由

```bash
curl -sS --noproxy '*' -D - -o /dev/null -X OPTIONS "$B/api/orders/coinpal"
# 期望：204，Allow: OPTIONS, POST
```

注意（重要）：**OPTIONS 单独不能证明路由存在**（CORS preflight 会接管任意路径，见 kb#124）。必须与 `/api/orders/{order_id}` 动态路由做同轮对照，例如同一个 OPTIONS 在动态订单路由上返回不同的 Allow/状态，才能把「静态挂载的 gateway 路由」与「动态泛路由」区分开。

### 3) 主判据之二：回调侧在验签前短路

```bash
curl -sS --noproxy '*' -o /tmp/cb.body -w '%{http_code} %{size_download}\n' \
  -X POST "$B/api/mail/coinpal" \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  --data 'orderId=32409899&status=completed&amount=0.11&currency=USD&signature=0000000000000000000000000000000000000000000000000000000000000000'
# 期望：200  {"data":"CoinPal is not enabled."}
```

对照组（必须同轮）：
- 同形表单打 mix / paydify / kucoin / coinbase → **401**（停在验签门，说明验签逻辑存在且先生效）；
- 同 URL 改 `Content-Type: application/json` → 500、len=0（handler 只吃表单，非缺陷）。

判据：coinpal 的响应发生在**签名校验之前**（否则应像其它通道一样 401），且返回明确的「未启用」业务文案 —— 这是 provider 未配置的直接证据，不是伪造签名成功。

### 4) 配置面佐证（只读）

```bash
curl -sS --noproxy '*' "$B/api/settings" -o settings.json   # 省略 key 会导出整张 settings 集合（见 kb#833）
# 判据：17 条文档中零 coinpal 命中；Payment Methods Web 值为 "Paydify, Mix"
```

## 三、判据速记

| 观察 | 含义 |
|---|---|
| coinpal 下单恒 500 + 通用文案，四健康通道同 body 200 | 通道 handler 已挂载但内部 provider 调用失败 |
| /api/mail/coinpal 200「CoinPal is not enabled.」 | 回调侧在验签前短路，provider 未配置 |
| 其它通道回调 401 | 验签门真实生效（对照成立） |
| /api/settings 无 coinpal、Payment Methods 无 CoinPal | 运营配置从未上线该通道 |
| 21 种 body × 44 种回调变体全同形 | 排除参数/编码问题 |

## 四、失败常见原因

1. **productId 不是真实在售品** → 健康通道也失败，差分失效。先去商品页/接口取一个真实 24 位 hex id。
2. **走了本机代理** → 500 被改写成 502/200 或 body 被截断。全程 `--noproxy '*'`。
3. **只打 coinpal 不打健康通道** → 无法证明是通道问题还是站点整体故障（本条的判定核心就是同 body 差分）。
4. **把 OPTIONS 204 当作路由存在的唯一证据** → 会误判（CORS 接管）；必须配动态路由对照。
5. **回调侧用 JSON 打** → 500 len=0，看起来像「死了」，其实只是 Content-Type 不匹配；必须用 form-urlencoded。
6. **通道列表随构建变化** → 重跑前先从 /api/settings 与前端 bundle 重新确认在售通道清单。

## 五、影响与利用边界

- 影响面：仅暴露「支付通道半上线」的部署状态与内部错误处理缺陷；**不能**由此直接伪造支付成功（回调仍在验签前被短路，无法进入业务入账逻辑）。
- 可用于：资产/支付面测绘、判断该站支付栈版本与运营配置、为后续通道级测试选定「已上线」对照通道。
- 关联条目：kb#947（nowpayments 零鉴权建单）、kb#833（/api/settings 整集合泄露）、kb#124（OPTIONS 误判方法论）。