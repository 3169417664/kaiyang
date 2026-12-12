# ASP.NET 业务端点 Int64 参数无 DTO 校验 → 未捕获异常回显完整 .NET 调用栈

## 0 原理与前提

后端把请求体字段直接下传到 Entity 层方法，**DTO 层既无类型校验也无范围校验**；Entity 层抛出未捕获的 `ArgumentOutOfRangeException`，框架把完整异常（含 `Parameter name:`、内部命名空间、类名、方法签名）序列化进 500 响应体的 `data` 字段。

前置：
- 一枚**已认证的低权账号 Bearer token** —— 该端点本身有鉴权（无 token 是 401），缺陷只在入参校验；
- JSON 信封后端（本例 `{"data":...,"errcode":...}`）；
- 信道：`curl --noproxy '*' --http1.1`；平台 mitm 代理对该域 TLS 握手异常 ⇒ 必须 `--resolve <api-host>:443:<origin-ip> -H 'Host: <api-host>'` 钉源站直连。

## 1 复现步骤

```bash
TOKEN='<REDACTED>'
API=https://<api-host>
C=(--noproxy '*' -sk --http1.1 --resolve <api-host>:443:<origin-ip> -H "Host: <api-host>")

# 0) 验活（必做）：期望 200，否则后续全部是 token 假阴性
curl "${C[@]}" -H "Authorization: Bearer $TOKEN" "$API/account/profile" -w '\n%{http_code} %{size_download}\n'

# 1) 四组变体
for B in '{"savingId":1}' '{"savingId":-1}' '{"savingId":9223372036854775807}' '{"savingId":"abc"}'; do
  curl "${C[@]}" -X POST "$API/api/v1/saving/redeem" \
       -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' \
       -d "$B" -w '\n%{http_code} %{size_download}\n'
done
```

## 2 判据与回显

四组全部 `HTTP 500 | 2562B` 且**逐字节同 sha**，响应体（截断）：

```json
{"data":"System.ArgumentOutOfRangeException: Specified argument was out of the range of valid values.\r\nParameter name: savingId\r\n   at Mustang.Entity.UserSaving.GetSavingById(Int64 savingId)\r\n   at Mustang.Web.TradeWeb.Http.SavingApiController.Redeem(Red...","errcode":...}
```

成立条件（三件套必须同时满足）：
1. 非数字字符串 `"abc"` **未**被 DTO 层拦为 400（被框架转换后仍进 Entity 层）；
2. 负数与 `Int64.MaxValue` 同样 500（无范围校验）；
3. 响应体含带 `Parameter name:` 的完整异常栈与内部命名空间 / 方法签名。

**证伪条件**：传非数字字符串返回 400、或 `Int64.MaxValue` 返回 400/404、或响应体不含异常栈 ⇒ 该端点 DTO 校验健全，本条不成立。

## 3 对照组：同批资金端点 DTO 是健全的（证明是特例而非全族）

```
POST /api/v1/balance/transfer {"Amount":-1}            → 400|45 {"errcode":400,"errmsg":"Amount is invalid."}
POST /api/v1/balance/transfer {"Amount":2147483648}    → 400|45 同形
POST /api/v1/saving/create   {"Amount":-1}             → 400|45 同形
POST /api/v1/exchange/create {"Amount":-1}             → 400|45 同形
```

⇒ 同一批测试里 Amount 类字段都有 DTO 边界校验，唯独 `saving/redeem` 的 `savingId` 完全无校验。这个对照是判"特例"与"全族现状"的分界线，务必跑。

## 4 影响边界（务必如实标注，不要升级）

- **成立**：稳定可复现的未处理异常 + 完整 .NET 调用栈回显，泄露内部类 / 方法 / 命名空间（`Mustang.Entity.UserSaving.GetSavingById(Int64)`、`Mustang.Web.TradeWeb.Http.SavingApiController.Redeem(...)`），可用于暴露面画像与类型推断。
- **未成立**：无任何资金效果 —— 四组变体后 `POST /balance/list` 与 `/balance/snapshot` 与基线**逐字节零差异**（`[{"balance":0.0,...,"currency":"USDT"},{"balance":0.0,...,"currency":"FTUSDT"}]`），`GET /saving/orders` 恒 `{"data":[],"errcode":0}`。
- **未测**：`savingId` 的归属校验（他人 savingId 是否可 redeem）—— 需要先产生至少一条 saving 订单才能构造正向对照，属下一轮前置条件。**不要把"参数无校验"直接写成 IDOR。**
- 同主机已有一条既定的 500 堆栈回显通道（上限 = 方法签名级：零连接字符串 / 零凭据 / 零绝对路径）。本条只是 saving 族的又一个触发点，新增价值仅限"该端点参数无校验"这一事实，不构成新的升级路径。

## 5 常见失败原因 / 假阴性

- **走 mitm 代理** → TLS 握手异常，curl 返回 `000` ⇒ 必须 `--noproxy '*'` + `--resolve` 钉源站。
- **token 过期** → 先 `GET /account/profile` 验活（期望 200）。
- **漏带 `Content-Type: application/json`** → 走模型绑定失败分支得到 400，会误判为"有校验"。
- **只测 `{"savingId":1}`**：正常值可能因业务状态返回业务错误（订单不存在等），必须四组变体一起看是否同形同 sha，单发无法定性。
- **把 500 当可利用**：先做写后对账；没有余额/订单变化就只能按 info-expose 计（本例 low）。
- **只比状态码不比 sha**：不同异常可能都是 500，必须比 `sha256` 与正文是否含 `Parameter name:`。

## 6 复用价值

这是一个可移植的探法：任何 .NET / Java 后端遇到"整型 ID 类字段"，都可用「正常值 + 负数 + 类型上界 + 非数字字符串」四组变体做一次 DTO 校验健全度扫描；**唯一区分点在于响应是否在参数校验层就被拦（400）还是落进 Entity 层抛栈（500）**。发现 500 后再用同批端点做对照组，避免把单点缺陷误报成全族缺陷。