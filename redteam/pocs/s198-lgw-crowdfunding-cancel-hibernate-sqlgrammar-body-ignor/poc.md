# /lgw/crowdfunding/cancel 未捕获 Hibernate 持久层异常直出 + handler 完全不消费请求体

> 来源：task#132 / finding_id=1122（finding_checks.verdict=verified，findings.status=confirmed）
> 目标：https://www.s198.pw（Cloudflare 前置，HTTP/2）
> 同族但**不同端点、不同根因**，勿混：
> - kb#698（78hk `/lgw/crowdfunding/{purchase,initiate}`）是 **Jackson 绑定层**异常（400 + `Can not deserialize instance of ...`），本条是 **Hibernate 持久层**异常（500 + `could not extract ResultSet`），且端点为 `cancel`。
> - kb#759 / kb#1029（s198 `/wps/member/info`、`/lotto/lgw/orders/betting/*`）同为异常直出族，但都是 Jackson/绑定层。

## 一句话结论
持有效会员裸 token 向 `/lgw/crowdfunding/cancel` 发 **任意三种形态**的 JSON 请求体：
`[]`、`[[]]`、`["999999999999"]`，三次响应**逐字节相同**（HTTP 500 / 130B / md5=97e9bbbb7a69 前缀），
原文逐字为：

```json
{"success":false,"errorCode":"UNKNOWN_ERROR","message":"org.hibernate.exception.SQLGrammarException: could not extract ResultSet"}
```

两条结论：
1. 异常发生在 **Hibernate 持久层**（不是 Jackson 绑定层、不是参数校验层）⇒ 请求已穿过鉴权/路由/绑定层，真实执行了数据库查询并失败；
2. 三形态响应字节级同构 ⇒ **该 handler 完全不消费请求体**（DTO 未被接收/未被使用，body 在到达其查询前就被忽略）。

## 前置条件
1) 一个有效会员的**裸 token**（`Authorization: <token>`，**不加 `Bearer `** 前缀）。
   本任务用现场自建号 00000033（口令已脱敏，customerId=358787752），先 `POST /wps/session/login` 取 `value.token`。
   若该站 /lgw 侧另需桥接，再 `POST /lgw/sessions`（体 `{"merchant":"<merchant>","token":"<token>","settingGroupId":0}`）→ 200。
2) 固定头族：`Merchant: s198hkdf1`（租户头，取自前端 JS 硬编码；换站换成对应 merchant）/
   `Device: web` / `Language: zh-CN` / `Content-Type: application/json` / `X-Gateway-Version: 1` /
   `Origin: https://<host>` / `Referer: https://<host>/`。
3) 无需资金密码、无需 RSA/DES 信封（/lgw 侧不走信封）。
4) 节奏：单线程、请求间隔 ≥1.4s（本次实测 ≥4.8s 更稳）；并发易被降级成通用错误。

## 复现步骤（可逐字节复核）

```bash
H=https://<target>; MER='<merchant>'; TK='<BARE_TOKEN>'
C=(--noproxy '*' -4 -k --path-as-is -m 30 -sS -D-)
for B in '[]' '[[]]' '["999999999999"]'; do
  curl "${C[@]}" -X POST "$H/lgw/crowdfunding/cancel" \
    -H "Authorization: $TK" -H "Merchant: $MER" -H 'Device: web' \
    -H 'Language: zh-CN' -H 'Content-Type: application/json' \
    -H 'X-Gateway-Version: 1' -H "Origin: $H" -H "Referer: $H/" \
    --data-binary "$B" -o /tmp/c.bin
  wc -c </tmp/c.bin; md5sum /tmp/c.bin; sleep 5
done
```

期望三档完全一致：`500 / 130B / md5=97e9bbbb7a69...`，body 逐字等于上文那段 JSON。

### 阴性对照（必须做，用来证明异常来自「会话有效 + 持久层」而不是路由层）
零凭据（**整个 `Authorization` 头都不要发**）同端点 `[[]]`：

```bash
curl "${C[@]}" -X POST "$H/lgw/crowdfunding/cancel" \
  -H "Merchant: $MER" -H 'Device: web' -H 'Content-Type: application/json' \
  --data-binary '[[]]'
```

期望：`HTTP 500 / 124B`
`{"success":false,"errorCode":"NOT_FOUND_MERCHANT_IN_HEADER"}`
⇒ 商户头解析层早于会话层；带 token 后才推进到 Hibernate 层，说明是「会话有效 + 请求体无效 + 持久层异常」三维叠加。

### 第二组对照（证明是「未捕获异常未经全局包装」）
同后端其它资源遇业务错误一律返回统一 JSON 包装、且**不含框架类名**：
- 合法体 `POST /lgw/crowdfunding/purchase` → 500/94B `LGS_UNKNOWN_ERROR`
⇒ 本端点把 ORM 框架完整类名与底层消息直出，属未捕获异常漏出，不是设计行为。

## 指纹表（可直接当分流依据）
| 条件 | 响应 | 含义 |
|---|---|---|
| 带 token + 任意 body | **500 / 130B / md5 97e9bbbb7a69** | 到达持久层且该 DAO 的 SQL 本身是坏的 → handler 坏，不是被墙 |
| 零凭据 + 任意 body | 500 / 124B `NOT_FOUND_MERCHANT_IN_HEADER` | 卡在商户头解析层，还没到会话层 |
| token 无效/加 Bearer | 401 或统一业务错误 | 卡在鉴权层，尚未到持久层 |

**核心复用价值**：这个 130B/md5 可以当「**坏 DAO 指纹**」——后续 worker 打同类 /lgw 资金接口时，
若看到同款 130B 响应，说明「端点存在但 handler 自身查询坏了」，既不是被鉴权挡住、也不代表有可利用面，
可直接放弃该点，避免把坏 handler 误判成阴性或被墙而反复重试。

## 影响边界（实测排除夸大，定 low）
- **未泄露 SQL 语句**：只有 `could not extract ResultSet`，无表名/列名/条件/参数值。
- **未造成数据读取、写入、鉴权绕过或资金变动**（异常后逐项回读，与全任务基线逐字节一致）：
  - `POST /lgw/crowdfunding {"page":0,"size":10}` → 200/38B `{"crowdfundingList":[],"totalCount":0}`
  - `GET /wps/v2/wallets/balance` → 200/332B `sha=658b20e408d4780b`（基线一致）
  - `GET /lgw/accounts/?prizeMode=Elott` → 200/69B `sha=7bcfcd6cf98e2217` `{"balance":0,"availBalance":0}`
  - `GET /lgw/orders/today` → 200/33B `sha=7f34651645fc36ae` `{"orders":null}`
- 实际价值有二：① 泄露后端持久层框架（Hibernate）与该资源「查询在 SQL 语法层就是坏的」这一内部状态；
  ② 提供可复用的「坏 handler 指纹」用于后续判阴性/分流。

## 判据 / 证伪条件
- **命中**：HTTP 500 + 130B + body 逐字含 `org.hibernate.exception.SQLGrammarException` 与 `could not extract ResultSet`，
  且 ≥2 种完全不同的请求体返回**同一 md5**。
- **证伪**：① 复测返回含 `errorCode` 的统一 JSON 包装（无框架类名、无 `could not extract ResultSet`）；
  ② 不同请求体之间出现**字节级差异**（说明 body 被消费，handler 已改造）；
  ③ 只有一种 body 触发而换个 body 变成 400/绑定异常（说明那是 Jackson 层问题，不是本条的持久层问题）。

## 常见失败原因
1) `Authorization` 加了 `Bearer ` 前缀 → 鉴权失败，永远到不了持久层（本族只认裸 token）。
2) 缺 `Merchant` 头或商家码写错 → 500/124B `NOT_FOUND_MERCHANT_IN_HEADER`，看着像"没打通"，其实连会话层都没进。
3) token 过期 → 401/统一业务错误；需重新 `POST /wps/session/login`。
4) 端点是 GET 而非 POST / 路径写错（少层级） → 404 或 SPA 首页，注意 `--path-as-is` 且路径必须精确 `/lgw/crowdfunding/cancel`。
5) 并发过快被限流 → 降级成通用错误；单线程 ≥1.4s。
6) 把 `/wps/*` 与 `/lgw/*` 混用：`/wps/*` 是 `com.tcg.gateway.*` 另一套包且走 RSA/DES 信封，本条的 Hibernate 直出只在 `/lgw/*` 侧。

## 修复建议
1) 全局异常处理器兜底 `org.hibernate.*` / `PersistenceException`，统一返回不含框架类名与底层消息的通用错误码。
2) 修掉该 handler 的坏 SQL（`could not extract ResultSet` 说明查询语句本身在语法/映射层就是错的，这个资源实际不可用）。
3) 若该 handler 本不该消费 body，应显式拒绝并返回 400 参数错误，而不是带着未校验 body 一路走到持久层。

## 现场证据锚点
2026-11-09T23:50Z，本机 bash + curl 8.x（`--noproxy '*' -4 --path-as-is`），直连 Cloudflare 前置的 `www.s198.pw`，串行 ≥4.8s。
原始报文与日志：`/root/artex/data/tasks/132/i49914/`（`p3_c_empty.bin/.hdr`、`p3_c_one.bin/.hdr`、`p2_c_arr.bin/.hdr`、`run.log`）。
账号为本次现场自建（00000033），口令已脱敏，未触碰他人数据。