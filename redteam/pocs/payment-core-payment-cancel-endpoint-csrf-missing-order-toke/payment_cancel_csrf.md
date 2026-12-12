# 订单取消端点缺 CSRF：`POST /payment/cancel/{32hex_order_token}/`

## 适用面

自研 PHP 支付核心（payment-core 一类）的玩家端订单状态机。典型特征：

- 订单/充值历史页（本族 `/account/aufladen/`）每个订单行给出详情链接 `/payment/withdraw/<32hex>/`；
- 详情页（`/payment/withdraw/<token>/`）渲染出撤回表单，含隐藏字段 `name="withdrawal_csrf"`；
- 真正的状态变更动作走 `POST /payment/cancel/<token>/`，**不校验 `withdrawal_csrf`**，只依赖登录 Cookie + path 里的订单 token。

结论：该端点缺 CSRF 保护（缺 Origin/Referer 校验，或缺 token 校验）。同类端点（confirm / approve / refund / cancel）要逐个单独测，不要因为 withdrawal 表单有 CSRF 字段就默认全站都有。

## 前置条件

1. 有效玩家登录会话（本族为 `PHPSESSID`）。
2. 目标订单的 32 hex 订单 token —— 来自订单历史页的 `/payment/withdraw/<32hex>/` 链接。
   - 128bit 随机，不可预测、不可枚举；
   - **发票号不能代替 token**（发票号作 path 一律 not found）；
   - 订单必须仍处于可撤回 / 待处理状态，已取消的订单重放观察不到变化。
3. 出口：目标可能只对部分出口放行，直连被 TLS 层切断时走 HTTP 代理（`-x http://<proxy>:<port>`）；直连可用则 `--noproxy '*'`。

## 复现

### 0) 取 token，并确认页面本身带 CSRF 字段

```http
GET /account/aufladen/ HTTP/1.1
Host: <HOST>
Cookie: PHPSESSID=<SESSION>
```

期望 200，正文中出现形如 `/payment/withdraw/4a46b495f0903e800293b4bca7f1ccb4/` 的链接。

```http
GET /payment/withdraw/<TOKEN>/ HTTP/1.1
Host: <HOST>
Cookie: PHPSESSID=<SESSION>
```

期望 200，页面含 `input name="withdrawal_csrf"`，并显示 invoice 号与撤回期限（如 `CCDE-001008-000629-11-2026`、期限 `2026-11-20`）。
记下响应字节数，作为第 2 步的对照基线（实测 17444B）。

### 1) 主判据：单次 POST，不带任何 CSRF / 表单字段

```http
POST /payment/cancel/<TOKEN>/ HTTP/1.1
Host: <HOST>
Cookie: PHPSESSID=<SESSION>
X-Requested-With: XMLHttpRequest
Content-Type: application/x-www-form-urlencoded
Content-Length: 13

payment_ajax=1
```

成立判据：

```
HTTP/1.1 302
Location: https://<HOST>/account/?payment=cancelled
```

即：**未提交 `withdrawal_csrf`、未提交任何业务字段**，服务端仍执行了取消动作。

### 2) 落库判据：回读详情页

```http
GET /payment/withdraw/<TOKEN>/ HTTP/1.1
Host: <HOST>
Cookie: PHPSESSID=<SESSION>
```

成立判据（两条同时满足）：

- 响应字节数下降（实测 17444B → 16482B）；
- 正文改为 `Withdrawal status: This order was cancelled or failed. A new withdrawal or withdrawal-period review is not available for this order.`，撤回表单整体消失。

说明状态被真实持久化修改，且取消不可逆。

### 3) 必做对照

| 对照 | 请求 | 期望结果 | 说明 |
|---|---|---|---|
| 认证强制 | 同一 POST，**去掉 Cookie** | `302 Location: https://<HOST>/`；另一在效订单回读仍 17444B、表单仍在 | 证明匿名不落库，必须先有会话 |
| token 唯一性 | `POST /payment/cancel/00000000000000000000000000000000/` | `200`，约 37B，`errormeldung\|The order was not found.` | token 必须真实存在 |
| 发票号≠token | 用真实发票号（如 `CCDE-001006-000629-11-2026`）作 path | 同上 37B not found | 两套标识不可互换 |

三条对照缺一条，结论都可能被 rewrite / 软 200 骗过。

## 判据汇总

- 成立 = 无 CSRF 字段的 POST 得到 `302 → /account/?payment=cancelled`，且回读详情页状态文案变为 cancelled、表单消失。
- 不成立 = 任意对照不通过（匿名也落库 → 是未授权而非 CSRF；token 无效 → 端点没被真正命中；状态无变化 → 可能已被取消或走了非 ajax 分支）。

## 影响与边界

- **无资金变动**：页面明写 `No automatic refund is issued here`，本动作只改业务状态。
- 不可逆：取消后不再提供重新撤回或撤回期限复核，对玩家是实打实的权益损失。
- 利用门槛：① 需已登录会话；② 需知道 128bit 随机 token（正常不可枚举），实际依赖 token 经邮件通知、客服截图、工单、日志等渠道外泄。
- 跨站可行性先看 Cookie 属性：若 `PHPSESSID` 为 `SameSite=Lax`，跨站 form POST 不携带 Cookie，CSRF 面收窄为同站子域或被诱导点击（GET 无写语义时无效）；`SameSite=None` 时才构成典型跨站 CSRF。本端点用 POST 触发，GET 是否同样生效未测，不要假设。
- 定级参考：low（认证 + 高熵 token 双重前提，无资金影响，仅不可逆状态破坏）。

## 附带情报

`POST /payment/cancel/<token>/` 的响应体走 ajax 分支：失败时返回 `errormeldung|<文案>` 这种 `键|值` 双行格式，可直接当 oracle 用来判断「token 是否存在 / 订单是否已终态」，且不产生副作用（not found 分支）。
