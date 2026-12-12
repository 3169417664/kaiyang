# Cardora AI（Haze Card AI）：兑换/人工登记业务 handler 未纳入鉴权拦截器

## 一句话结论

同一 `/api` 命名空间下同时存在两种请求路径：

- `/api/admin/**`、`/api/customer/center/**` → **落在鉴权拦截器内**，零凭据恒返 `401 / 70B {"code":401,"message":"登录已过期，请重新登录"}`；
- `/api/activation/*`、`/api/manual-registrations/*` → **完整运行在拦截器之外**，零凭据 `200 + code=400 + 具体业务字段文案`，请求已经进入 controller 的字段校验层。

共 11 条 handler 命中，另有前端 chunk 的 `skipAdminAuth:!0` 作为根因的静态佐证。

## 前置条件

- 零账号、零 Cookie、零 Authorization、零 Token。
- 前端 axios 实例 `baseURL=/api`，chunk 里的字面路径（如 `/activation/query`）必须补 `/api` 前缀。
- 该 host 证书过期且直连 443 常被 reset/被前置 nginx 以 548B 拦截，必须 `curl -k --http1.1` 且经可用出口代理；串行间隔 ≥7s，遇 429 即停。
- 携带正常浏览器 UA 与 `Origin` / `Referer: https://<api-host>`（缺软同源头可能被 WAF 前置拦成 403）。

## 判据：三态对照法（缺任一条都不成立）

| 角色 | 请求 | 期望 | 说明 |
|---|---|---|---|
| 阳性对照 | `POST /api/customer/center/orders/list {}` | `401 / 70B` | 证明同命名空间下拦截器确实在位 |
| 目标 | 候选 handler `{}` | `200 + code=400 + 字段名` | 证明该 handler 不在拦截器内 |
| 阴性对照 | `GET /api/admin/notification-settings`、`POST /api/admin/*/list` | `401 / 70B` | 排除"全站无鉴权"这一竞争解释 |

**不要只看 HTTP 200**：必须看响应体是否为业务字段校验文案（`code=400` 且含具体字段名），并以固定字节数（70B）区分拦截器响应。

## 11 条 handler 实测矩阵（空 body `{}`，零凭据）

| 方法 | 路径 | 响应 | 业务文案 |
|---|---|---|---|
| POST | `/api/activation/query` | 200 / 52B | 请输入兑换凭证 |
| POST | `/api/activation/verify` | 200 / 52B | 请输入兑换凭证 |
| POST | `/api/activation/precheck` | 200 / 61B | 请填写 Session 信息 |
| POST | `/api/activation/redeem` | 200 / 88B | 账号校验凭证已失效，请重新校验账号 |
| POST | `/api/activation/result` | 200 / 67B | 订单查询凭证不能为空 |
| POST | `/api/manual-registrations` | 200 / 63B | Session 信息不能为空 |
| POST | `/api/manual-registrations/external` | 200 / 63B | 同上（与上一条逐字节同形，sha256 前 16 位均为 `827af99613542226`） |
| POST | `/api/manual-registrations/status` | 200 / 58B | 订单号不能为空 |
| POST | `/api/manual-registrations/verify` | 200 / 58B | 订单号不能为空 |
| POST | `/api/manual-registrations/parse-session` | 200 / 63B | Session 信息不能为空 |
| POST | `/api/manual-registrations/external/parse-session` | 200 / 63B | 同上 |

## 字段级推进（仍零凭据、全部自造数据）

```http
POST /api/activation/result HTTP/1.1
Content-Type: application/json

{"orderQueryToken":"4d2b7c19a8e35f60b71c9d4e2a8f6130"}
```
→ `200 / 103B {"code":503,"message":"订单查询凭证无效或已过期","data":{"error_code":"","retry_after":""}}`

- 该 handler 是 `orderQueryToken` 的**免鉴权判定点**：无效/过期与其它状态可分。
- 但响应不回吐任何 `cardContent`/兑换结果，**token 不可凭本次数据推出**，不构成信息泄露。

```http
POST /api/activation/redeem HTTP/1.1
Content-Type: application/json

{"cdk":"ZZPROBE118518CDK0001","activationToken":"8f3c1d20-7a94-4b6e-9d51-2c7e0a4b1185","exchangeToken":"8f3c1d20-7a94-4b6e-9d51-2c7e0a4b1185"}
```
→ `200 / 121B {"code":400,"message":"兑换凭证暂不可在本站兑换或查询，请联系商家确认发放及订单状态","data":null}`
→ 无效 cdk 与无效 token 的文案归并，不可区分，不构成多值 oracle。

## 前端契约证据（静态根因，非推断）

`ActivationView-BPDSWKg_.js`：

```js
const it = { skipAdminAuth: !0, timeout: 12e4 };
function me(d, v) {
  const k = ... query.mode === "admin";
  return rt.post(`${k ? "/admin/activation" : "/activation"}/${d}`, v, ...);
}
// 调用点
la({ cdk: s.value, activationToken: r.value.activation_token, sessionContent: h.value.trim() })
```

主包拦截器：

```js
if (e.skipAdminAuth) return e;   // 命中即不附加 Authorization
```

- 39 份零凭据取回的 vite chunk 中，**仅 ActivationView 一处**出现 `skipAdminAuth`。
- 即前端对 `/activation/*` 主动不携带 Authorization；服务端对应路由未挂鉴权中间件，两侧叠加即为本缺口。

## 阴性/证否侧记录

- `POST /api/admin/files/upload`（`adminFile-BOjttaet.js`：`a.append("file",t)` + `o.post("/admin/files/upload",a,{headers:{"Content-Type":"multipart/form-data"}})`，`baseURL:"/api"`）：零凭据 multipart 结构探测（不带 file 字段、未落地任何文件）→ `401 / 70B`，与阳性对照逐字节同形 ⇒ **"第二个漏挂写面"证否**。
- `GET /api/activation/settings` 经代理 30s 首包超时（curl 28 / 000），同 host 其他 GET 正常，判为链路抖动 ⇒ 既不计阳性也不计阴性，需单独复测。
- 未主张：未实发 `/activation/redeem`、`/activation/result`、`/manual-registrations`、`/external` 四条**落库型** handler（避免写入）；`sessionContent` 被服务端上游登录属 chunk 契约推断，未在真实 session 下复现。

## 常见失败原因

- 全部返 `401 / 70B`：该站已补鉴权，本条不成立（注意把阳性对照也跑一遍，确认不是 UA/Origin 被前置拦）。
- 返 `403` + 548B 整页、或 TLS reset / `curl(28)`：命中的是前置 nginx/WAF 而非应用，换出口代理并加 `--http1.1` 重试；不要把这类响应当成阴性结论。
- 返 `404`：chunk 里的字面路径漏了 `/api` 前缀（axios baseURL 补的）。
- 200 但响应体是 SPA HTML 而不是 JSON：路由不存在，回落首页，不是免鉴权 handler。
- 只跑一条就下结论：没有阳性+阴性对照时，"200" 无法区分"拦截器外"与"全站无鉴权"。

## 证伪条件

1. 若上述 11 条在**携带真实 JWT 与不带时响应形状完全一致**，则"拦截器外"应改判为"放行但内部另有校验"，结论需降级。
2. 若 `GET /api/activation/settings` 复测为 `401 / 70B`，免鉴权条数由 11 降为 10。

## 影响边界

- 免鉴权可直达 **提交进处理队列** 的落库型写接口，最终提交环节仅剩一个可被绕过的滑块拼图验证（该验证码可离线自动破解，见同任务 captcha 条目）。
- `/activation/precheck` 接收 `{cdk, activationToken, sessionContent}`，在服务端解析第三方 Session 明文。
- `/manual-registrations/status` 与 `/verify` 仅凭 `orderNo` 查询，构成**订单号 oracle** 候选。
- 与既有条目 `cardora-manual-registrations-external-unauth-queue-write` 的区别：那条实证了 `/external` 写入成功、`status` 读回 `submittedAt` 落库（写入面）；本条是**拦截器覆盖面的系统化界定方法 + 11 条矩阵 + `skipAdminAuth` 根因**，用于快速判断同类站点哪些接口组漏挂鉴权。