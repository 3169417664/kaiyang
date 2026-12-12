# SHELL-API v33.2.7 /api/expenses/finance/* 功能开关门控先于鉴权中间件

## 0. 结论（一句话）

`/api/expenses/finance/bank-accounts`、`/api/expenses/finance/bank-transactions` 在**完全匿名**（无 token / 无 Cookie）下返回 **403 + 61B `{"message":"The Expense Center is disabled.","success":false}`**，而同一实例上鉴权保护端点的匿名基线是 **401 + 158B `AUTH_REQUIRED`**。`/api/status` 里 `ExpenseCenterEnabled=false`，说明该 403 来自业务功能开关，且该门控执行在鉴权中间件**之前**。门一旦置 true，匿名请求会直接抵达门后的鉴权层——属「可一次性重开的预置暴露面」。当前门关闭，无数据泄露，低危。

## 1. 前置条件

- 能直连源站，**必须 `--noproxy '*'`**（本机/平台 HTTP 代理会污染 403/401 结论）。
- 目标为 SHELL-API / New API 系 `:3000` 明文网关，Host 必须钉到真实 vhost（同一 IP 常多套 vhost，Host 错会全 404）。
- 全程只读；对写方法只发空 JSON `{}`，不要提交任何资金字段。

## 2. 复现步骤（串行，间隔 ≥3s）

### 2.1 指纹 + 匿名鉴权基线（必须先做）

```bash
UA='Mozilla/5.0 ... Chrome/xxx'

# 版本与功能开关
curl -sS -i --noproxy '*' -m 20 -A "$UA" -H 'Host: <vhost>' \
  http://<origin_ip>:3000/api/status
# → 200，含 "version":"v33.2.7"、"ExpenseCenterEnabled": false、"DataExportEnabled": true

# 全站匿名基线（后面所有差异都以它为准）
curl -sS -i --noproxy '*' -m 20 -A "$UA" -H 'Host: <vhost>' \
  http://<origin_ip>:3000/api/user/self
# → HTTP 401 / 158B
# {"code":"AUTH_REQUIRED","message":"You are not authorized to perform this operation.
#  You are not logged in and no access token was provided.","success":false}
```

### 2.2 门控证明（匿名撞功能门，不是撞鉴权）

```bash
curl -sS -i --noproxy '*' -m 20 -A "$UA" -H 'Host: <vhost>' \
  http://<origin_ip>:3000/api/expenses/finance/bank-accounts
# → HTTP 403 / 61B {"message":"The Expense Center is disabled.","success":false}

curl -sS -i --noproxy '*' -m 20 -A "$UA" -H 'Host: <vhost>' \
  http://<origin_ip>:3000/api/expenses/finance/bank-transactions
# → 403 / 61B 同体
```

### 2.3 写方法同门（证明门在方法派发之前）

```bash
curl -sS -i --noproxy '*' -m 20 -A "$UA" -H 'Host: <vhost>' \
  -X POST -H 'Content-Type: application/json' --data '{}' \
  http://<origin_ip>:3000/api/expenses/finance/bank-accounts
# → 403 / 61B 同体（不是 401，也不是 405）
```

### 2.4 404 归属对照：方法未注册 ≠ 路由不存在

```bash
curl -sS -i ... http://<origin_ip>:3000/api/expenses/finance/bank-statements        # GET  → 404 / 154B Invalid URL
curl -sS -i ... -X POST -H 'Content-Type: application/json' --data '{}' \
  http://<origin_ip>:3000/api/expenses/finance/bank-statements                       # POST → 403 / 61B 功能门
# 随机路径对照
curl -sS -i ... http://<origin_ip>:3000/api/zz_not_exist_<rand>                      # → 404 / 140B
```

GET 落到 404、POST 落到门 → 该族只注册了 POST；三态（401 / 403 / 404）互不混同。

### 2.5 归因：功能「开」的族回 401，「关」的族回 403

```bash
curl -sS -i ... -X POST -H 'Content-Type: application/json' --data '{}' \
  http://<origin_ip>:3000/api/export/billing-summary
# DataExportEnabled=true → 401 / 158B AUTH_REQUIRED
```

同一实例、同类业务族：开着的功能先过鉴权（401），关着的功能先撞门（403）⇒ **功能门控排在鉴权中间件之前**。

## 3. 判据表

| 响应形态 | 含义 |
|---|---|
| `401` / 158B `AUTH_REQUIRED` | 正常：鉴权中间件在位，且该功能开关为开 |
| `403` / 61B `The Expense Center is disabled.` | **本条**：功能门关，门控先于鉴权 |
| `404` / 154B `Invalid URL` | 该路由/方法未注册（GET 与 POST 必须分别打） |
| `200` + 业务 JSON | 门已开：立刻判鉴权是否也在——免鉴权直出即高危 |

## 4. 失败 / 误判的常见原因

- **走代理**：403 可能来自代理或前置 WAF，结论全错。必须 `--noproxy '*'` 直连 IP + Host。
- **只打 GET**：该族只注册 POST 的方法会回 404，容易被误判成「路由不存在」。
- **拿兄弟实例对照**：`:3008`（v0.12.1 血统）用有效 role=1 会话（uid=46，`GET /api/user/self` 200/622B）打同族 9 条全部 `404 Invalid URL`——该血统不注册 expenses 族，403 差分只在主站 `:3000` 血统出现。
- **不看 `/api/status`**：不确认 `ExpenseCenterEnabled` 的值，无法区分「门先于鉴权」与「路由缺失 / 统一拦截」。
- **对写接口发非空 body**：会造成真实写入。本族是出款账户面（bank-accounts / bank-transactions），只发 `{}`。

## 5. 证伪条件

若管理员把 `ExpenseCenterEnabled` 置 true 后，匿名 GET 该族仍返回 `401 AUTH_REQUIRED`（而不是业务 JSON 或其它鉴权后形态），则「门先于鉴权」判读作废。当前 403-vs-401 差分与 `/api/status` 的 `ExpenseCenterEnabled=false` 互证。

## 6. 影响与后续动作

- 当前门关：无数据泄露、零 200 业务面，定 low。
- 价值：这是**可一次性重开的预置暴露面**。门开后第一步用同一批请求重放：
  - `200` + 业务 JSON → 鉴权未挂/漏挂，匿名直达资金域（升级高危）；
  - `401` → 鉴权在位，转常规越权 / 业务逻辑测试。
- 同族排查面：`/api/expenses/**`、`/api/export/**`、`/api/accounting/**`、`/api/agency/**` 等由同一批 feature gate 控制的族，凡「开关关闭 + 403 特征文案」的，都按本条方法判定层序。