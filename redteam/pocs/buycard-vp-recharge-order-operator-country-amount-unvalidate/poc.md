# buycard.vip 移动充值建单 /buycard-vp/v1/recharge/order：三处业务校验缺失（可真实建单）

## 一、结论

匿名调用 `POST /wp-json/buycard-vp/v1/recharge/order`（通过 Turnstile 后）**可真实建单**，服务端对以下三点均不做校验：

| # | 缺失的校验 | 实测构造 | 结果 |
|---|---|---|---|
| 1 | `operator_id` 与 `country_code` / 手机号的归属一致性 | 尼日利亚 MTN 运营商 + 菲律宾号 `+639171234567`，`amount=500`（NGN） | 200 建单成功，`order_id=23896` |
| 2 | `operator_id` 白名单（是否真实存在） | `operator_id=999999`（不存在） | 不报错，**静默回退默认运营商**建单，`order_id=23898` |
| 3 | 金额上下限（限额只做在报价端点） | `amount=4.99` 先被 `/recharge/price` 判 **400**，同一值投 `/recharge/order` | 200 接受并建单，`order_id=23894`；`/order-received/` 渲染 `Value: 5 PHP / $0.09` |

三笔订单均在 `/order-received/` 页面渲染出可核对的「资金下发链路验证额 + 面额」，物证齐全。

**根因形态**：校验被拆散在「报价端点」与「写入端点」两处，只在前者落地；运营商-号码归属关系与运营商白名单则两处都没有。

## 二、前置条件

1. **出口未被 Cloudflare 拉黑**。本环境实测：直连 → `403 / 5664B` `Attention Required! | Cloudflare`；代理 `127.0.0.1:21103` → 连接失败；仅 `SOCKS5 127.0.0.1:17890` 得正常 200。这是出口问题，不是目标行为，换出口即可。
2. **一个真 Turnstile token**。该接口与结账侧不同，没有「客户端可控字段可短路 siteverify」的分支，空 token / 伪 token 一律被门挡；token 需真浏览器在对应页面取得。
3. 无需账号、无需 `cf_clearance`、无需邮箱验证。
4. 路径形态：该站 `/wp-json/...` 常被 Cloudflare 打成 `520 / 16B`，**优先走** `/?rest_route=/buycard-vp/v1/recharge/order`。

## 三、复现步骤

```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'
PX='--socks5-hostname 127.0.0.1:17890'   # 换成实测可用的出口
T=https://buycard.vip

# 0) 出口健康自证（每轮必做，否则结论作废）
curl -sk -m 20 -A "$UA" $PX "$T/wp-links-opml.php" -o /dev/null -w '%{http_code} %{size_download}\n'
#    期望 200 186
```

### 步骤 1：取真值（真实 operator_id 与报价基线）

1. 打开目标站的移动充值目录页（各国家/运营商列表），记录真实 `operator_id` 及其所属国家、可用面额档位。
2. 用报价端点问一次边界金额（本环境 `4.99` 返回 **400**），把它记为「报价侧认为非法」的对照组金额。

> 报价端点：`/?rest_route=/buycard-vp/v1/recharge/price`（GET/POST 以站点实际为准）。
> 这一步的价值是拿到**合法的 operator_id 与金额边界**，否则无法区分「服务端没校验」和「你参数写错了」。

### 步骤 2：判据一 —— 运营商与号码归属不交叉校验

请求形态示意（**字段名以站点实际为准，不要照抄**）：

```http
POST /?rest_route=/buycard-vp/v1/recharge/order HTTP/1.1
Host: buycard.vip
Content-Type: application/json
X-Requested-With: XMLHttpRequest
Referer: https://buycard.vip/<移动充值目录页>/

{"operator_id": <尼日利亚 MTN 的 id>, "country_code": "PH", "phone": "639171234567",
 "amount": 500, "cf-turnstile-response": "<真 token>"}
```

判据：`200` 且回显真实 `order_id`（实测 `23896`）。
若返回运营商/号码不匹配类错误 → 该校验存在（或已修复），结论不成立。

### 步骤 3：判据二 —— 不存在的 operator_id 静默回退

同一请求，仅把 `operator_id` 改为 `999999`：

```json
{"operator_id": 999999, "country_code": "...", "phone": "...", "amount": ..., "cf-turnstile-response": "<真 token>"}
```

判据：不返回 400/参数错误，而是照常建单（实测 `23898`）。
「静默回退默认运营商」意味着**运营商标识没有白名单/存在性校验，且回退行为对调用方不可见** —— 下游可能因此给错误的运营商发起充值。

### 步骤 4：判据三 —— 绕过 /recharge/price 的金额上下限

把步骤 2 的 `amount` 换成报价端点已判 400 的值（本环境 `4.99`）：

判据：`200` 建单（实测 `23894`），随后

```bash
curl -sk -m 30 -A "$UA" $PX "$T/order-received/<order_id>/?key=<order_key>" -o rc.html
grep -oE 'Value:[^<]*' rc.html
# 期望渲染出 Value: 5 PHP / $0.09 一类「面额 + 实付」对
```

即：**限额只存在于 quote 层，真正落单的 write 层不设防**，可生成报价端点拒绝的金额；面额按四舍五入进位渲染。

## 四、判据速查

| 观察 | 结论 |
|---|---|
| `/recharge/price` 400 而 `/recharge/order` 200 + order_id | 限价校验未下沉到写入端点（缺陷 3） |
| 跨国运营商 + 号码组合仍 200 + order_id | 归属一致性未校验（缺陷 1） |
| `operator_id=999999` 不报错且建单 | 无白名单、静默回退（缺陷 2） |
| `/order-received/` 渲染出 Value 与实付 | 建单真实、可核对，不是空壳响应 |
| 403 `Attention Required` / 403 5KB 挑战页 | 出口被封，样本作废 |
| `520 / 16B` | `/wp-json/` 形态被 CF 边缘打掉，换 `?rest_route=` |

## 五、影响边界（如实限定）

- 本条证明的是**下单侧校验缺失**：匿名可生成「任意运营商 × 任意号码 × 越界金额」的真实订单，并在订单回执页核对面额。
- **建单成功 ≠ 资金下发成功**。能否变现取决于后续支付环节（是否真扣款、是否真向上游发起充值）。复用本条时把「能不能建单」与「能不能拿到卡/话费」分开判定。
- 与本任务另一条结账侧条目（`buycard-checkout-turnstile-createaccount-branch-skip`）**不是同一处**：那条是 `?wc-ajax=checkout` 的 Turnstile 分支短路；本条是 `buycard-vp/v1/recharge/order` 的业务校验缺失，本接口没有 createaccount 那种短路。

## 六、复现注意

1. 原始请求体未随任务包提供，上文字段名（`operator_id` / `country_code` / 手机号 / `amount`）来自已验证记录中的观测项，**实际字段以站点返回的目录页与前端 bundle 为准**。
2. 每条结论都必须有「合法基线」对照：先证明你手里的 operator_id 与金额是报价端点认可的，再证明 write 端点对同一组值/越界值的态度不同。
3. 每轮前夹一次 `GET /wp-links-opml.php`（期望 200/186B）自证出口干净；CF 挑战页会伪造出「校验生效」的假象。
4. 真 Turnstile token 有时效与一次性，重新取 token 后要重取基线。

## 七、推广面

**「校验只做在报价/预览端点，落单端点不设防」** 是充值、发卡、礼品卡商城的高频分层缺陷。打同类站点时固定做三件事：

1. 把 `price` / `quote` / `estimate` 端点当成「服务端认可的取值域」，再用 `order` / `create` 端点复投被拒值；
2. 对任何「运营商 / 商品 / 档位 / 渠道」类 id，先投一个明显不存在的值看是报错还是静默回退（静默回退往往是下游错配的入口）；
3. 对任何「地区 / 手机号 / 国家码 / 币种」组合做交叉拼接，验证服务端是否真的把维度绑定在一起。