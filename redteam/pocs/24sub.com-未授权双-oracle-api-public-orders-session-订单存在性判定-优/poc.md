# 未授权订单存在性 oracle + 优惠券有效性 oracle

## 前置条件

- 零账号 / 零 Cookie / 零 Token；目标公网可达。
- `curl -sk --noproxy '*'` 直连；带桌面 UA 与 `Content-Type: application/json`。
- 串行、间隔 ≥1s；出现 429 立即退避，不要并发。

## 复现步骤

### A) 订单存在性 oracle

```bash
H='https://24sub.com'
# 1) 不存在/格式非法订单号作负控
curl -sk --noproxy '*' -X POST "$H/api/public/orders/session" \
  -H 'Content-Type: application/json' -A "$UA" \
  -d '{"orderNo":"ZZZ-NOT-EXIST-0001"}' -D - -o neg.txt

# 2) 已知真实订单号作正控（用自建订单，勿用他人单）
curl -sk --noproxy '*' -X POST "$H/api/public/orders/session" \
  -H 'Content-Type: application/json' -A "$UA" \
  -d '{"orderNo":"<自己的真实订单号>"}' -D - -o pos.txt
```

判据：两次响应的 **HTTP 码 + 字节数 + body 文案（或错误码）** 三量能稳定分叉，且重复打同值结果一致 → oracle 成立。若两者逐字节相同（统一 404/统一空对象），则只是兜底，不是 oracle。

### B) 优惠券有效性 oracle

同前缀下定位券码校验端点（从主站 bundle grep `coupon` / `promo` / `code` 得到真实路径）。三态校准：

| 输入 | 期望判别 |
|---|---|
| 随机不存在码 | 无效分支 |
| 本站公开活动码（若有） | 有效分支 |
| 已使用码（自建账号消耗一次） | 已用分支 |

判据：三态文案/错误码互不相同，且对同一码重复请求结果稳定 → 可做字典枚举。

## 常见失败原因

1. 请求体字段名猜错（`orderNo` / `orderId` / `sessionId`）→ 全部落到参数错误分支，看起来"不可区分"。用 OPTIONS 或前端 bundle 确认真实字段名。
2. 边缘层对高频请求返回统一 429 → 误判为 oracle 无效；先降速，再用同值重复打确认稳定性。
3. 把"接口存在"当成"数据可读" —— 本条的产出是判定位，不是订单详情。

## 影响边界

坐实：未授权的判定能力（订单是否存在、券码是否有效）。不坐实：读取订单内容、绕过支付、取得可用券。