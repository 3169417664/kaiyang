# Ourbit /api/platform/account/sub/* 子账号资产接口：零凭据枚举 DTO 必填字段与校验顺序

## 适用面 / 原理

Ourbit 交易所把「子账号资产查询」挂在 `/api/platform/account/sub/` 前缀下，同族存在**两条不同控制器**的路由，校验链长度与终点门都不同：

| 路由（GET） | 零凭据可见的校验链 | 终点 |
|---|---|---|
| `/api/platform/account/sub/{spot,contract}/asset` | `digitalId` → `currency` | `10001 User not exists` |
| `/api/platform/account/sub/asset/{spot,contract}/` | `digitalId` → `currency` → `page` → `pageSize` | `10009 User not log in.` |

服务端处理顺序是：

1. **Spring MVC 参数绑定**
2. **必填参数校验**（缺参回 `{"code":400,"msg":"param <X> is missing"}`）
3. 业务校验 → `10001 User not exists`
4. **会话门** → `10009 User not log in.`

鉴权（会话门 / 用户门）排在参数绑定**之后**，因此零 Cookie / 零 Token 的请求不会被 401 拦住，而是先命中第 2 层。补齐一个字段后错误立刻前移到下一个字段 —— 这就把**内部 DTO 的必填字段名与校验顺序**完整交给匿名者。

两条路由前缀高度相似但**不是同一个控制器**（尾斜杠族多两级），所以对同族路线做测绘时必须两条都打，只看一条会漏字段。

## 前置条件

- 零账号、零 Cookie、零 Token、零签名头
- **必须 `curl --noproxy '*'` 直连**：该 vhost 对平台 mitmproxy 出口 TLS 断连，走代理 = 全假阴性
- 请求头固定 `Accept: application/json` + `language: en-US`
- 串行间隔 ≥0.95s（避免风控）
- 只读 GET，不写状态

## 第 0 步：确认打到源站应用层（而不是网关统一拦截页）

```bash
B='https://www.ourbit.io'; H=(-H 'Accept: application/json' -H 'language: en-US')
curl -sS --noproxy '*' "$B/api/platform/account/sub/spot/asset" "${H[@]}" -w ' [%{http_code} %{size_download}B]\n'
# → 200 | 47B {"code":400,"msg":"param digitalId is missing"}
```

判据：拿到的是**字段级 JSON 文案**（不是 401 裸信封、不是静态壳、不是 CDN 拦截页）⇒ 已越过网关、进了 Spring 参数绑定层。
若这里回 `{"code":10009,...}` 或 45B `not login`，说明参数层不在会话门之前，本条目结论**方向相反、不成立**。

## 第 1 步：无尾斜杠族 —— digitalId → currency（47B → 46B → 38B）

```bash
P="$B/api/platform/account/sub/spot/asset"
curl -sS --noproxy '*' "$P"                             "${H[@]}" -w ' [%{http_code} %{size_download}B]\n'
# 200 | 47B {"code":400,"msg":"param digitalId is missing"}
curl -sS --noproxy '*' "$P?digitalId=1"                  "${H[@]}" -w ' [%{http_code} %{size_download}B]\n'
# 200 | 46B {"code":400,"msg":"param currency is missing"}
curl -sS --noproxy '*' "$P?digitalId=1&currency=USDT"    "${H[@]}" -w ' [%{http_code} %{size_download}B]\n'
# 200 | 38B {"code":10001,"msg":"User not exists"}     md5 前缀 ad46efbc115e
```

`/contract/asset` 与 `/spot/asset` 同前缀、同四层、同 md5 ⇒ 两条对称接口同一实现。

**判读**：错误文案随参数补齐**严格前移**，即每个字段名都是服务端真实绑定的 DTO 属性（不是猜的）。

## 第 2 步：有尾斜杠族 —— 多两级 page / pageSize，终点是 10009

```bash
Q="$B/api/platform/account/sub/asset/spot/"
curl -sS --noproxy '*' "$Q"                                              "${H[@]}" -w ' [%{http_code} %{size_download}B]\n'
# 200 | 47B param digitalId is missing
curl -sS --noproxy '*' "$Q?digitalId=1&currency=USDT"                    "${H[@]}" -w ' [%{http_code} %{size_download}B]\n'
# 200 | 42B {"code":400,"msg":"param page is missing"}      md5 前缀 39ebde36841a
curl -sS --noproxy '*' "$Q?digitalId=1&currency=USDT&page=1"             "${H[@]}" -w ' [%{http_code} %{size_download}B]\n'
# 200 | 46B {"code":400,"msg":"param pageSize is missing"}
curl -sS --noproxy '*' "$Q?digitalId=1&currency=USDT&page=1&pageSize=10" "${H[@]}" -w ' [%{http_code} %{size_download}B]\n'
# 200 | 39B {"code":10009,"msg":"User not log in."}         md5 前缀 d434e9f62b52
```

**关键**：四个参数全部补齐后才落到 `10009` ⇒ 该路由的**会话门确实在参数绑定之后**。
这也是零成本判定「哪条子账号接口把鉴权放在参数层之后」的探针：参数层响应 = 鉴权可被穿透观察，10009 = 已到门。

## 第 3 步：10001 **不是** digitalId 的对象存在性 oracle（边界，别夸大）

对 `digitalId` 代入 40+ 取值逐一发送：

- 12 个公开名册的真实 uid（此处不列举，脱敏）
- `0..30`、`50`、`99`、`100`、`101`、`999`、`1000`、`9999`、`100000`、`1000000`、`2147483647`、`-1`
- `1.0`、`01`、`+1`、`0x1`、`1e3`、`abc`、`null`、`true`、`[1]`、超长整数（20 位）

**全部**返回同一 `200 | 38B`（md5 前缀 `ad46efbc115e`）；`currency` 换成 `USDT/BTC/ETH/usdt/XXX/空` 亦同。

⇒ `10001` 是「会话用户不存在」的**固定门**，不是 digitalId 维度的对象存在性判定，**未回吐任何账户/资产数据**。
后续 worker 不要在这条线上刷量做 IDOR 枚举 —— 已被证否。

## 第 4 步：前端「子账号鉴权裁剪」载体对服务端零作用（阴性结论）

对 `overview`、`asset/spot/`、`asset/contract/`、`transfer/logs`、`sub_account/transfer/list`、`spot/asset`、`contract/asset` 逐一投入：

- header：`skipUcenterToken: true`、`signNoToken: true`、`parentMemberId: <uid>`
- query：同三参数
- JSON body：同三参数
- 叠加 `Cookie: u_id=<uid>`

结果**逐字节同 md5**，与无载体基线一致：

| 路由 | 基线响应 |
|---|---|
| `overview` / `transfer/logs` | 200 / 39B `{"code":10009,"msg":"User not log in."}`（`d434e9f62b52`） |
| `sub_account/transfer/list` | 200 / 45B `{"code":401,"msg":"not login","_extend":null}`（`af8327d60d8b`） |
| `do_transfer`（POST JSON `{}`） | 200 / 35B `33333` 参数错误（`7c087a2514b8`） |

⇒ 前端那三个「子账号鉴权裁剪」开关**纯前端语义**，服务端完全不采信，排除「携带载体绕过会话门」的路线。

## 失败 / 假阴性排查

| 现象 | 原因 |
|---|---|
| 无参数即回 `10009` 或 45B `not login` | 该实例参数层不在会话门之前，本结论不成立（与本文方向相反） |
| 401 / 33B 裸信封 | 网关策略变了，请求没进到应用层 |
| `curl: (35)` / TLS EOF / 空响应 | 走了平台 mitm 代理，改 `--noproxy '*'` 直连 |
| 尾斜杠与非尾斜杠响应混同 | 网关做了路径归一化，双控制器结论不成立 |
| 任一 digitalId 返回带 `data` 的响应 | **升级为 IDOR**，必须重新定级并另存条目（本文档只覆盖 low 级信息暴露） |
| 反复 429 | 串行间隔加大到 ≥3s |

## 影响上限（不夸大，别升级评级）

**已成立**：
1. 匿名可枚举子账号资产接口的**内部 DTO 字段名与必填顺序**（digitalId / currency / page / pageSize）；
2. 暴露「会话门位于参数绑定之后」这一实现事实，可作为同族路由的**门位探针**；
3. 同族两条路由的字段集与门位可被匿名完整测绘。

**未成立**：
1. 无 `code:0`；
2. 无任何资产 / 划转 / 子账号数据回吐；
3. 无 token 下发、无 Set-Cookie；
4. 未写入任何数据；
5. `10001` 不是对象级 oracle。

## 与同 target 其它条目的关系（避免误用）

- `/api/platform/*` 资金写面（POST 提币/划转/定投）的鉴权缺失与 DTO 推平 → 见 `ourbit-platform-api-fundwrite-zerocred-dto-oracle`（该条覆盖 POST 写面 + address_tab/payee 门位判据；本条覆盖 GET 子账号资产读面 + **必填顺序**逐层枚举 + 10001 阴性边界）。
- 数组语法二值字段 oracle（`X[0]=true` → 500/51B vs 33333/54B）→ 见 `ourbit-ucenter-mix-login-check-array-binder-dto-field-oracle`，与本品「缺参文案前移」是两种不同的枚举机理。