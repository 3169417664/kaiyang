# Bitrefill POST /v2/accounts/deposit：非法档位返回 500 + invalid_package 回显；商品可用性与内部引用口径不一致

## 一句话结论

`POST https://api.bitrefill.com/v2/accounts/deposit` 对任何不在档位表内的 `amount` 返回 **HTTP 500 + `error_code=invalid_package`**（语义上应是 400 客户端错误），并在 message 中回显客户端提交的具体档位值，构成「该档位是否合法」的状态码 oracle；同时同一商品 id `bitrefill-deposit-usd` 在 `GET /v2/products/{id}` 侧对该账号回 **403 `not_available`**，而 deposit 端点内部照常引用它组单，两处商品可用性口径不一致。

## 前置条件

1. 自有 Bitrefill 账号自助签发的 Personal Bearer key（`Authorization: Bearer <key>`，账号设置内生成；余额 0 即可，不需要真实付款）。
2. 美国出口：该站按地域放行，发请求前先 `GET https://www.bitrefill.com/cdn-cgi/trace` 确认 `loc=US`。
3. 请求间隔 ≥5s（该端点 ratelimit 约 60/w=600）；curl 走 HTTP/2。

## 复现步骤

### 0) 出口自检

```bash
curl -sS --noproxy '*' https://www.bitrefill.com/cdn-cgi/trace | grep -E '^(ip|loc)='
# 期望 loc=US；非 US 会在地域校验阶段被拦，是最常见的假阴性来源
```

### 1) 非法档位 → 判据：HTTP 500（而不是 400）+ invalid_package + 回显档位值

```bash
curl -sS --noproxy '*' -w '\n[%{http_code} %{size_download}B]\n' \
  -X POST https://api.bitrefill.com/v2/accounts/deposit \
  -H "Authorization: Bearer <OWN_KEY>" \
  -H 'Content-Type: application/json' \
  -d '{"currency":"USD","payment_method":"usdc_base","amount":0.001}'
```

实测回显（206B）：

```http
HTTP/2 500
{"meta":{"currency":"USD","amount":0.001,"payment_method":"usdc_base","_endpoint":"/account/deposit"},"message":"Package 0.001 is not available for operator USD Store Credit","error_code":"invalid_package"}
```

同样命中（同一端点、不同非法档位值）：`0.0001`、`1e-7`、`1e15`、`9007199254740993`（2^53+1）——全部 500 + `invalid_package`，且 message 逐字回显提交值。

### 2) 合法档位对照 → 判据：HTTP 200，档位合法则进入建单流程

```bash
curl -sS --noproxy '*' -w '\n[%{http_code} %{size_download}B]\n' \
  -X POST https://api.bitrefill.com/v2/accounts/deposit \
  -H "Authorization: Bearer <OWN_KEY>" \
  -H 'Content-Type: application/json' \
  -d '{"currency":"USD","payment_method":"usdc_base","amount":0.01}'
```

实测回显（节选）：

```json
HTTP/2 200
{"data":{"id":"<invoice-id>","status":"not_delivered",
 "payment":{"method":"usdc_base","address":"0x...","currency":"USDC","price":10000,"status":"unpaid"},
 "orders":[{"product":{"id":"bitrefill-deposit-usd","name":"USD Store Credit"}}]}}
```

判读：`payment.price=10000` 是 USDC 6 位小数（=0.01 USD），与目录档位一致；`payment.status=unpaid` 说明只是建单、未付款。**500/200 二分稳定复现 ⇒ 调用方可仅凭状态码判定档位合法性**，而这本应是 400/200 的客户端错误语义。

### 3) 目录侧同商品对照 → 判据：403 not_available

```bash
curl -sS --noproxy '*' -w '\n[%{http_code} %{size_download}B]\n' \
  https://api.bitrefill.com/v2/products/bitrefill-deposit-usd \
  -H "Authorization: Bearer <OWN_KEY>"
```

实测回显：

```http
HTTP/2 403
{"message":"This product is not available for your account","error_code":"not_available"}
```

判读：步骤 2 中该商品能被 deposit 内部引用并生成订单，步骤 3 中目录侧却判定该商品对该账号不可用 ⇒ 对外商品可用性白名单与内部下单引用是两套口径。

## 影响与边界（重要）

- 定级 low：属于错误处理/状态码语义缺陷 + 客户端输入回显 + 内部商品 id（`bitrefill-deposit-usd`）在非公开目录中可见 + 两套商品可用性口径不一致。
- 金额与支付方式的核心校验真实生效：正数、类型、`balance` 自充禁用、币种与支付通道匹配均有效；**未发现余额铸造（balance minting）、零元下单或低价下单成立的证据**。不要把本条当作获卡通道。
- 未验证的延伸方向（勿直接引用为结论）：商品可用性口径不一致是否可被用于跨账号/跨地区购买本应下架的商品。本次仅用自有账号、余额 0、全程未付款。

## 失败时的常见原因

- 非美国出口 → 地域拦截或风控挑战；先用 `/cdn-cgi/trace` 确认 `loc=US`。
- 请求过快 → 429 / Cloudflare 挑战；串行间隔 ≥5s。
- 打错域名 → `/v2/*` 在 `api.bitrefill.com`（www 同后端但前端契约是 `/api/accounts/*`，不是 `/v2`）。
- Bearer 无效/过期 → 401；Personal key 需在账号设置内自助签发。
- `amount` 恰好取到合法档位 → 200，不能作为缺陷证据；先跑 `0.01` 基线确认能进入建单层，再用 `0.001` 等非法值做 500 判定。