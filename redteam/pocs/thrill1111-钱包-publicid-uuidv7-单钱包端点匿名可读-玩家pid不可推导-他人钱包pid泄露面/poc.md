## 鉴权矩阵（实测 2026-11-14，curl_cffi chrome131 + GET thrill1111.com/ 预热）
| 端点 | 匿名 | 他人Bearer | 说明 |
|---|---|---|---|
| GET /api/v1/wallets/{walletPublicId}?fiatCurrency=USD | **200 完整钱包对象** | 200 | 无鉴权+无属主校验（finding #378）|
| GET /api/v1/wallets?fiatCurrency=USD（列表） | 403 token_not_found_in_request | 200 self-scope | 鉴权正常，playerId/publicId/playerPublicId 注入参数全被无视 |
| POST /api/v1/wallets {currency,fiatCurrency,playerId} | - | 200 | 幂等返回自身已有钱包，playerId 被无视，无跨用户写 |
| 任意玩家 publicId 打单钱包端点 | 404 wallet_not_found | 同 | 与随机 UUID 同响应，10 个 VIP 层级样本一致 |

## wallet publicId 结构（UUIDv7）
- version nibble=7、variant=10xx；48-bit 毫秒时间戳 + 12-bit rand_a + 62-bit rand_b
- 校准（两账号）：player→首 crypto 钱包偏移 253ms / 245ms；crypto 钱包间步长 10-14ms；fiat USD 钱包时间戳独立（KYC 提交时创建，与注册批相隔数小时）
- 结论：时间戳可从玩家 publicId 推导，但后 80-bit 随机 → **从玩家 pid 枚举钱包 pid 不可行**

## 他人 wallet publicId 泄露面排查（全阴性）
1. tip 单据 GET /transfer/v1/players/self/tips/{id} → 字段仅 cryptoAmount/cryptoTotalAmount/id/players[{status,username}]/status，无钱包
2. 列表端点 query 注入（playerId/publicId/playerPublicId=他人 pid）→ 200 但仍返回自己 25 钱包
3. POST /v1/wallets 带 playerId → 返回自身钱包
4. player-game-activity profile（他人可读）只含 bet/game publicId，无 wallet pid
- 下一步唯一门槛：WS Centrifuge 全局频道推送（recentwins/rain，#2704 已打通 101 配方）或移动端 API 是否带 wallet pid

## 操作情报
- 新注册号存活窗口极短：i2802ctl 注册后**立即**登录 200 可用；i2802cal 注册后约几分钟登录即 403 invalid_user_error（冻结）。后续「独立新注册号」配方必须在注册后立即用完所需动作。
- Fastly 限频 ~8 发；3.3s 间隔全程未触发限流。