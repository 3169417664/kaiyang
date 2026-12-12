# siren.cam POST /api/checkout：未知 tierId 静默回退默认档 + 档位标识归一化过宽

## 一句话
`POST /api/checkout`（零鉴权建单）只按 `tierId` 查价格档位表：**匹配不上任何档位时不返回 400/422，而是静默回退到 tier-50 的 18.99 USD 档**。同时档位标识经过 trim + 小写 + 下划线归一（`TIER-10` / `tier_10` / `"tier-10 "` 都等同 `tier-10`）。构成「服务端价格档位白名单校验缺失 / 静默降级到默认档」的业务一致性缺陷。

> **重要边界**：回退方向是**变贵**（tier-10 4.99 → 18.99），不是变便宜，因此**不能**用来低价下单 / 零元获卡。真正值得复用的一条副结论是：请求体里的 `totalAmount` 被完全忽略，服务端按档位表重算 —— 客户端改 `totalAmount` 压价这条路已证否。

## 前置条件
- 零账号、零 Cookie、零 Authorization（该端点本身就是零鉴权建单）。
- `curl -sS -k --http1.1 --noproxy '*'`：站点仅 HTTP/1.1，偶发 TLS 断连（HTTP=000）重试即可；不要走本机代理，避免字节数/响应被改写。
- **限速**：请求间隔需 > 约 3 秒，否则返回 `429 Too many order requests`。建议 3.2~6 s。
- 已知档位表（`GET /api/products` 实测）：tier-10=4.99 / tier-25=9.99 / tier-50=18.99 / tier-100=34.99 / tier-200=64.99 / tier-400=119.99 USD。

## 复现步骤

### 0) 价格表基线
```bash
H=https://<TARGET>
curl -sS -k --http1.1 --noproxy '*' "$H/api/products" -o products.json
python3 -c "import json;d=json.load(open('products.json'));print([(p['id'],p['priceUsd']) for p in d['products']])"
# 期望含 {"id":"tier-50","priceUsd":18.99} 与 {"id":"tier-10","priceUsd":4.99}
```

### 1) 合法档位对照（证明端点按档位计价）
```http
POST /api/checkout HTTP/1.1
Host: <TARGET>
Content-Type: application/json

{"tierId":"tier-10","productName":"t","quantity":1,"totalAmount":4.99,"paymentMethod":"crypto","coin":"BTC"}
```
期望 `200 {"success":true,"orderId":"ord_xxxxxxx","totalAmount":4.99,"lockedCoinAmount":"...","rateUsd":<汇率>}`

### 2) 核心：未知档位静默回退
依次试 `tier-0` / `tier-0.01` / `tier-1` / `tier-5`（都不在价格表里）：
```http
POST /api/checkout HTTP/1.1
Host: <TARGET>
Content-Type: application/json

{"tierId":"tier-0","productName":"t","quantity":1,"totalAmount":4.99,"paymentMethod":"crypto","coin":"BTC"}
```
实测四条全部 `200 success:true`，且 `totalAmount` 一律 **18.99**（= tier-50 的价），无任何 "tier not found" 提示。
→ 服务端对 `tierId` 无白名单校验，匹配失败时落到默认档。

### 3) 档位标识归一化过宽
`TIER-10`（大写）、`tier_10`（下划线）、`"tier-10 "`（尾随空格）均得 `totalAmount=4.99`，说明服务端做了 trim + lower + `_`→`-` 归一后再查表。

### 4) 负控（排除「统一拦截伪 200」）
```http
POST /api/checkout ...
{"tierId":null,"productName":"t","quantity":1,"totalAmount":4.99,"paymentMethod":"crypto","coin":"BTC"}
# 或 {"tierId":"",...}
```
期望 `400 {"success":false,"error":"Product tier is required."}`
→ 同一端点对空档位明确 400，说明第 2 步的 200/18.99 是真实结算结果，不是兜底响应层。

## 判据表
| 响应 | 语义 |
|---|---|
| 200 + totalAmount=4.99（tier-10） | 正常档位计价，对照成立 |
| 200 + totalAmount=18.99（tier-0 / tier-0.01 / tier-1 / tier-5） | **未知档位静默回退 tier-50，缺陷成立** |
| 200 + 金额随 TIER-10 / tier_10 / "tier-10 " 变为 4.99 | 标识归一化过宽，缺陷成立 |
| 400 `Product tier is required.` | 空/缺 tierId 走必填校验（负控，不是回退分支） |
| 429 `Too many order requests` | 限速，降速重试，不影响结论 |
| 400/422 `unknown tier` 之类 | 该部署已加白名单校验 ⇒ 方向关闭（记 negative） |

**成立三条件**：① 同一端点合法档位按各自价格结算；② 未知档位返回 200 且金额等于**价格表中另一档**（不是 0、不是请求体 totalAmount）；③ 空 tierId 明确 400（排除统一响应层）。

## 失败常见原因
- **恒 429**：间隔太短，降到 5 s 以上。
- **HTTP=000 / TLS 断连**：站点仅 HTTP/1.1 或有 IP 风控，重试 + 加浏览器 UA，确认 `--http1.1`。
- **所有 tierId（含乱填）都返回同一金额且空 tierId 也 200**：可能是统一响应层/演示环境，不要下结论。
- **未知档位返回 400/404**：说明该部署已有档位白名单，方向关闭。
- **想用 totalAmount 压价**：无效，服务端忽略该字段（实测 tier-0 + totalAmount=4.99 仍按 18.99 计价）。别在这条路上耗时间。

## 影响与边界
- 影响：任何拼错/伪造 `tierId` 的建单都会被按默认高档（18.99 USD）计费，用户被多收钱；档位标识解析过宽让「看起来非法」的标识也被接受。属业务一致性 / 服务端参数校验缺陷。
- **对验证者无直接获利**：回退只会让便宜档变贵，方向不利，故 severity=low。不能据此主张「低价/零元获卡」。
- 未测：默认档是否随部署/配置变化（本文的 18.99 来自该实例价格表）；`quantity` 与档位价的组合行为；`paymentMethod` 其他取值是否走不同计价分支。