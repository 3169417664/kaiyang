# /api/payment/return 支付回跳零鉴权零验签（只跳转、不写支付态）

## 0. 结论与边界（先读）

- **成立**：`GET /api/payment/return` 对 `order_id` 是否存在、`trade_status` 是否伪造、`sign` 是否正确**全部不校验**。任意请求一律 `307` 到 `https://<HOST>/pay?order_id=<原样回显>&returned=1`，body 0 字节。前端拿到 `returned=1` 会展示「已返回 / 支付成功」类文案。
- **不成立**：该接口**不写订单支付态**。伪造回跳后回查订单仍 `status=pending`、`cardCode=null`。免支付出卡链路在此路径被切断。
- **不要外推**：真正回调 `/api/payment/notify` 的易支付 MD5 验签有效。全字段 form、JSON、GET、multipart、空 sign、省略 sign、`sign_type=RSA`、类型混淆 20+ 组一律 `400 "fail"`；把 `/api/payment/create` 下发的已签名 redirectUrl 参数原样重放也 `400`。零验签只存在于 return 这个前端回跳口。
- **定级 low**：危害限于「用户看到支付成功」与「服务端真实收款」解耦（社工 / 订单状态误导），不是支付绕过。

## 1. 前置条件

| 项 | 要求 |
|---|---|
| 凭据 | 无。零账号、零 Cookie、零 Token、零商户密钥 |
| 信道 | **必须直连**：`curl --noproxy '*'`（python `requests(trust_env=False)` / `urllib ProxyHandler({})`）。该目标走代理会间歇 TLS 断连，是本类假阴性的第一来源 |
| 订单号 | 可匿名 `POST /api/orders` 自建；若建单口已被 IP 级 429 限流，可复用历史单号 + 建单邮箱查询（`GET /api/orders/{id}?email=<建单邮箱>`） |
| UA | 桌面 Chrome 串即可 |

## 2. 三步复现（含决定性阴性对照）

```bash
H='https://<TARGET_HOST>'
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'
OID='<ORDER_ID>'
MAIL='<ORDER_EMAIL>'
PID='<站点易支付 pid>'

# Step 0 基线：必须 pending + cardCode=null，这是后续判「有没有被置 paid」的唯一判据
curl -sS -k --noproxy '*' -A "$UA" "$H/api/orders/$OID?email=$MAIL"
# 期望：200 {"success":true,"order":{"status":"pending",...,"cardCode":null}}

# Step 1 伪造回跳：真实单 + 伪造 TRADE_SUCCESS + 全 0 签名
curl -sS -k --noproxy '*' -A "$UA" -D - -o /dev/null \
  "$H/api/payment/return?order_id=$OID&trade_status=TRADE_SUCCESS&out_trade_no=$OID&money=50.00&pid=$PID&sign=00000000000000000000000000000000&sign_type=MD5"
# 期望：HTTP/2 307，location: https://<HOST>/pay?order_id=$OID&returned=1，content-length: 0

# Step 2 不存在的单号（连 sign 都不带）：响应必须与 Step 1 同形
curl -sS -k --noproxy '*' -A "$UA" -D - -o /dev/null \
  "$H/api/payment/return?order_id=GETGPT0000000000000000000000&trade_status=TRADE_SUCCESS"
# 期望：同样 307 + location ...&returned=1

# Step 3 决定性阴性对照：回查订单，必须仍 pending + cardCode=null
curl -sS -k --noproxy '*' -A "$UA" "$H/api/orders/$OID?email=$MAIL"
# 期望：status 仍 pending、cardCode 仍 null → 回跳口没有支付态写入
```

## 3. 判据

| 观察点 | 命中表现 | 说明 |
|---|---|---|
| Step 1 状态码/跳转 | `307` + `location: .../pay?order_id=<原样>&returned=1` + body 0B | 回跳被无条件接受 |
| Step 2 不存在单号 | 与 Step 1 **逐字同形**（307/同 location 结构） | 不校验订单存在性、不校验签名/归属 |
| Step 3 回查 | `status=pending`、`cardCode=null` | **决定性**：未落支付态、未出卡 |
| 前端表现 | `/pay?...&returned=1` 展示「已返回」 | `returned=1` 与真实 `paid` 解耦，可被用于状态误导 |

## 4. 机理与影响边界

- return 是**浏览器回跳展示口**，不是服务端支付通知口。它只负责把用户带回 `/pay` 页并带一个 `returned=1` 标记；订单状态机由 notify 驱动。
- 因此该接口的零验签**不足以**造成免支付出卡；但其存在让「用户以为支付成功」与「服务端实际未收款」可以同时成立，可用于客服欺诈、订单状态误导、社工话术（"我已付款，页面都显示返回成功了"）。
- 若目标是同类自研代充站，正确测试顺序：先打 return 看是否只跳转 → 再回查订单是否被写 paid → 只有写 paid/发码才升级为支付绕过；否则按 low 记录，不要反复投入。
- 真正的支付绕过应转向 notify / create 的验签与金额校验面（本实例 notify 为有效 MD5 验签，此路阴性）。

## 5. 常见失败原因（踩坑清单）

1. **走代理** → 间歇 TLS 断连/空回，误判「接口不存在」。必须 `--noproxy '*'`。
2. **不回查订单就下结论** → 只看到 307 就宣称「免支付成功」，实际订单仍 pending。必须做 Step 3 阴性对照。
3. **用 `example.com` 域邮箱建单** → 被建单黑名单拦 400，误判「无法建单」。换 gmail/qq 等域。
4. **把 return 的零验签外推到 notify** → notify 验签有效，会得出错误结论。两接口必须分开测。
5. **建单口 429** → 不要硬刷；复用历史单号 + 原建单邮箱查询即可完成回跳与回查。

## 6. 证伪条件

出现任一即说明本条不成立/需重测：

1. `/api/payment/return` 的响应因 `order_id` 是否存在或 `sign` 是否正确而分叉（如 404/400/不同 location）；
2. 调用后订单 `status` 变为 paid/已完成，或 `cardCode` 非空（即真的写了支付态）；
3. Step 2 的不存在单号被拒绝而 Step 1 被接受（说明存在订单存在性校验）。

本实例实测两种 `order_id` 响应逐字相同、回查状态恒 `pending`、`cardCode` 恒 `null`，证伪未触发。