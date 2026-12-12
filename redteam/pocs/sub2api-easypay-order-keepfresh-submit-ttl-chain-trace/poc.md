# Sub2API + 易支付：支付链接保鲜续期 + submit.php 一次性时效判明 + 多级中转链追踪到收银台

## 前置条件

- 拥有目标站任意正式 user JWT（Sub2API fork 注册零门槛，匿名拿 JWT）。
- 本机直连，先清掉代理变量（否则 submit.php 可能被代理搞挂、误判为空页）：

```bash
unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY all_proxy
```

## 核心发现（打法判据）

1. **订单状态翻车不会自动取消**：支付窗口 `expires_at` 过后，订单仍显示 `PENDING`，但 submit.php 已失效。**判据：** 过期后 submit.php 返回 `content-length: 0` 的空 200（多种 UA/Referer/POST 变体全空），说明该跳转页是**一次性 / 强时效**的——**必须在下单后数秒内（实测 ~4s 内）访问 pay_url 才能拿到跳转页和 code_url**。
2. **保鲜手法**：cancel 旧单 → 立即重新下单拿新 pay_url → 下单后几秒内访问 → 全链可重新打通。绕开"过期作废"最省事的路径就是不停续新单。
3. **聚合支付链每轮可能变**：同一站点的支付中转链路（易支付上级 pid 逐级换）每下一单都可能不同，别缓存上轮链路，每次现下单现跟踪。
4. **人工付款姿势**：不要事后补访 submit.php；直接用最终收银台 cashier 链接，或下单后立即浏览器打开 pay_url。

## 复现步骤

### 1. 确认旧单过期未付款（保鲜触发条件）

```bash
curl -s https://<target>/api/v1/payment/orders/<旧order_id> \
  -H "Authorization: Bearer <jwt>"
# 判据: 200, status=PENDING（expires_at 已过也仍是 PENDING）
curl -s https://<target>/api/v1/auth/me -H "Authorization: Bearer <jwt>"
# 判据: balance=0（未入账）
```

### 2. 取消旧单并重下新单

```bash
curl -s -X POST https://<target>/api/v1/payment/orders/<旧order_id>/cancel \
  -H "Authorization: Bearer <jwt>" -H "Content-Type: application/json" \
  -d '{"order_id": <旧order_id>}'
curl -s -X POST https://<target>/api/v1/payment/orders \
  -H "Authorization: Bearer <jwt>" -H "Content-Type: application/json" \
  -d '{"amount": 50, "payment_type": "alipay"}'
# 判据: 新订单返回 pay_url (形如 https://<一级网关>/submit.php?...&sign=<md5>)
```

### 3. 下单后 ~4 秒内立即访问 pay_url（时效关键）

```bash
curl -s "<pay_url>" -A "Mozilla/5.0 ... Chrome/..."
# 判据: 200, ~5KB HTML 跳转页, 含 code_url='https://<二级网关>/pay/submit/<id>/'
# 若返回 content-length:0 的空 200 → 跳转页已烧掉，只能 cancel+重下
```

### 4. 逐级表单 POST 跟踪支付链

每一级返回自动提交表单或 302，用 Python requests 或 curl 提取隐藏 input 逐级 POST：

```
<一级 submit.php> → <二级 /pay/submit/{id}/（pid 变） → <三级 /api/pay/submit → 302 <四级 /pay/submit/{id}/（pid 再变） → <五级 /api/pay/submit → 收银台 /pay/qrcode/{id}/
```

本轮实测链形：`cdnhk.33zn.com(pid=2805) → we.yinfukeji.com/pay/submit/(pid=1050, ¥52.90) → dw.ysqy0.cn/api/pay/submit → pay.ityc.net/pay/submit/(pid=1346) → wap.avuoo.com/api/pay/submit → wap.avuoo.com/pay/qrcode/{id}/（支付宝扫码 ¥52.90）`。

### 5. 验证最终扫码/收银台链接可达

```bash
curl -s -o /dev/null -w "%{http_code}" "<code_url 或 cashier 链接>"
# 判据: 200（Next.js 收银台页）
```

## 失败时的常见原因

- **submit.php 空 200**：超过下单后数秒才访问（一次性已烧），或本机代理变量未清导致中间人异常。→ cancel 重下，下单即访。
- **链接全 403/失效**：订单已过期作废，重新下单。
- **下单 400 INVALID_AMOUNT**：站点设有最低/最高限额，amount 需在 min/max 之间（如 50 通过，0.01/-50 被拒）。
- **链路 404**：中转链每轮变，旧链路不可复用，须本轮现跟踪。
- **收银台金额与订单不符**（如 ¥50 订单收银台 ¥52.90）：上级网关加价，属正常，不影响入账闭环。

## 证伪条件（充值闭环验证）

付款后 `GET /api/v1/payment/orders/<新order_id>`：若仍 PENDING / `auth/me` balance 仍 0，则充值未闭环，说明聚合支付上级未回调或回调失败。