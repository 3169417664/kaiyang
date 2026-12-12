# TG 充值 bot 金额/回调链路判据（@hujizhaobot → @OkayPayBot）

> 目标族：Telegram 聊天内输入金额 → bot 返回转账地址/订单 → inline 按钮确认的充值/托管支付 bot。
> 形态：inline keyboard 的 data 有 `toPay` / `input_pay_amount` / `order#<uid>#<usdt>#<points>` / `cancel#<ts><rand>`；下游 bot 深链 `shop_deposit--<hash>`，确认按钮 `ShopTransfer--shop_confirm_transfer--<tradeId>`。
> 环境：telethon 单进程，经 next.tgapi.de，acct2c(8530990836)，客户 api_id=2040。余额 0。

## 0. 结论速览

| 探针 | 实测响应 | 判定 |
|---|---|---|
| 点 `toPay` → `input_pay_amount` | 「✅请你输入充值USDT数量（1USDT起充值）」 | 存在“聊天文本直接成单”入口 |
| send `0x10` | 「⏰ 充值订单有效期至 2026-11-12 19:50:31 … 转账金额:`16.087` USDT … TAeqek4kD4YBGNRdSJPjuLpYA58Njj6rFN(TRC-20) … cancel#261112192031187691」 | JS `Number()` 语义（0x10=16），金额=输入+4 位随机尾 |
| send `1.5` | 1.5446 | 同上，小数直接采信 |
| send `1` / `0.0001` / `-5` | 「1USDT起充值！」 | 仅下限校验，无上限/负数/科学计数校验 |
| 新消息上改一位 data 点 `order#8530990836#5#50` | `DataInvalidError('Encrypted data invalid')` | callback_data 由 TG 服务端逐字节校验，无法手改 |
| 同刻点原 `order#8530990836#1#5000` | 正常返回 5.0537 USDT 订单页 | 对照组，证明消息未消费、非风控 |
| `shop_deposit--deadbeef…` | 「⚠️ 订单不存在」 | 深链只按 hash 查库 |
| `shop_deposit--<hash>--999` / `?amount=999` / 大写 hash | 仍 1 USDT 原价 | 追加参数无法改金额；hash 大小写不敏感 |
| 点 `ShopTransfer--shop_confirm_transfer--15151779` | 消息被编辑为「⚠️ 操作失败，余额不足」+ `Wallet--choose_deposit_way--deposit_tronlink_usdt` | 到达扣款层，卡内部余额 |
| 同消息再点一次 | `DATA_INVALID` | 一次性消费 |

## 1. 前置

- 一个可登录的 TG 账号（acct2c.session，api_id=2040，next.tgapi.de）；单进程、24h 内不换 IP，新号有风控。
- 目标 bot 私聊内可出 inline 键盘；余额 0 也能一路走到订单生成。
- 全程只点按钮/sendMessage，不真打款不记账。

## 2. 判据与命令（telethon）

### 2.1 入口确认
```python
# 取最新含 toPay 的消息 → 点它 → 再点 input_pay_amount
await client(messages.GetBotCallbackAnswerRequest(peer=bot, msg_id=m.id, data=b"toPay"))
await client(messages.GetBotCallbackAnswerRequest(peer=bot, msg_id=<新消息 id>, data=b"input_pay_amount"))
# 期望回：请你输入充值USDT数量（1USDT起充值）
```

### 2.2 金额语义探针（逐条发，保存回执）
```python
await client.send_message(bot, "0x10")     # 判据：回 16.xxx USDT 即 Number() 语义
await client.send_message(bot, "1.5")      # 1.xxxx 小数被采信
for v in ["1", "0.0001", "-5"]:
    await client.send_message(bot, v)      # 判据：全部回「1USDT起充值！」
```
订单回执里会带 `cancel#<ts><rand>`，与订单号同期生成。

### 2.3 callback_data 可伪造性（关键否定项）
必须在**未被点过的新消息**上试，否则会把“已消费”误判成“不可伪造”：
```python
await client(messages.GetBotCallbackAnswerRequest(peer=bot, msg_id=order_msg.id, data=b"order#8530990836#5#50"))  # 改一位
await client(messages.GetBotCallbackAnswerRequest(peer=bot, msg_id=order_msg.id, data=b"order#8530990836#1#5000")) # 原值
```
`DataInvalidError` vs 正常订单页 → TG 服务端逐字节校验；只有 bot 把用户输入回显进按钮才存在构造面。

### 2.4 深链改单
```python
for sp in ["shop_deposit--deadbeefdeadbeefdeadbeefdeadbeef",
           "shop_deposit--<hash>--999", "shop_deposit--<hash>?amount=999",
           "shop_deposit--<HASH大写>"]:
    await client(messages.StartBotRequest(bot=pay_bot, peer=pay_bot, start_param=sp))
```
乱 hash→订单不存在；其余变体→1 USDT 原价。

### 2.5 确认回调一次性
```python
await client(messages.GetBotCallbackAnswerRequest(peer=pay_bot, msg_id=m.id, data=b"ShopTransfer--shop_confirm_transfer--15151779"))
# 首次：空回执(✅)，消息被编辑成「余额不足」+ 选链按钮
# 二次：DATA_INVALID
```

## 3. 失败误判清单

- 拿已消费的 msg_id 试 data → 必 DATA_INVALID，先看消息是否已被编辑。
- 用 parseFloat 心智模型推 `0x10`（会以为回 0/1）；回 16.087 才是 Number 语义证据。
- 期望 `?amount=`/附加片段改价 → 本族只认 hash 查库。
- 余额 0 就收手 → 下单/校验/确认链路都过，回「余额不足」即已到达扣款层。
- 多进程/换 IP → 撞 24h 风控，症状与业务判据无关。

## 4. 未完成

余额 0 未产生真实记账。后续给 OkayPay 内部钱包充值后再点确认，验证 hash 单 + 一次性确认是否触发记账；若触发，可试「上游按 Number() 解析成单 / 下游按 hash 取单」的档位错配套利。