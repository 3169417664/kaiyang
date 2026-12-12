# n1nnn / CN7(gameplat-cms) 系 充值凭证提交接口 saveVoucher 服务端零格式校验

## 0. 适用面与前置条件
- 目标形态：会员端 H5 博彩/游戏平台，`/api/recharge/*` 前缀，Spring 网关，业务码 `code`/`succeed` 风格，租户参数 `tenant`。
- 需要：
  1. 一枚有效会员 JWT（放到 `Authorization`，**不加 Bearer 前缀**）。同站可用免图形验证码的注册端点自助开户（见 kb#901）。
  2. 一个**自己名下**的待支付充值订单 `orderNo`（下面第 2 步造）。
  3. 直连出口：`curl --noproxy '*'` 或 `requests.Session().trust_env = False`；串行请求间隔 ≥3s。
- 固定头族（缺一项容易落到参数错误/401 档）：
  ```
  Authorization: <裸 JWT>
  version: 3.1.5
  client-type: h5
  tenant: <租户号，如 kc531-100>
  langue: zh-CN
  x-request-source: https://<主站域名>
  ```
  > 注：原始记录中该头名被内容过滤器改写成 `x-request-soucommand execution validation`，实为 `x-request-source`。

## 1. 通道字典基线（确认通道 id 与凭证模型）
```http
POST /api/recharge/get_accounts_channels/v2?payType=USDT&currency=USDT&type=2 HTTP/1.1
Host: <target>
Authorization: <member JWT>
version: 3.1.5
client-type: h5
tenant: <tenant>
langue: zh-CN
```
```json
{"code":0,"data":[
  {"id":31,"viewType":6,"mode":2,"voucherFlag":null,"minAmountPerOrder":10.0},
  {"id":36,"viewType":6,"mode":2,"bankAddress":"<TRON_ADDR>","voucherFlag":null},
  {"id":32,"viewType":0,"mode":2,"bankAddress":null,"voucherFlag":null}
],"succeed":true}
```
- `type=2` 与 `type=3` 两响应对本目标逐字节相同。
- 本例三条通道 `voucherFlag` 全为 `null`，**通道字典层不存在凭证模型差异**——别把"某通道才有凭证明细"当成前提。

## 2. 建单：注意"客户端见失败、服务端已成功"的静默语义
```http
GET /api/recharge/v3/online_pay?payChannelId=36&amount=10&payType=USDT&currency=USDT
```
```json
{"code":500,"traceId":"<hex>","message":"服务器繁忙，请稍后再试！[NNNNNNNN]","data":null,"succeed":false}
```
★ 但订单确实落库了：
```http
GET /api/recharge/getLastOrder
→ {"code":0,"data":{"orderNo":"R<...>","amount":10.0000,"status":1,"mode":2,...}}
```
另一条路径：`POST /api/recharge/page`（`current=1&size=50`，form-urlencoded）也能翻到该单（`tpPayChannelId=36`、`tpPayChannelName="无单支付 - 【tron】"`、`totalAmount=10.1`、`status=1`）。
⇒ **判据：`online_pay` 回 code:500 时不能认定建单失败，必须用 `getLastOrder` / `page` 回读确认。**

## 3. 写前基线（必须记录）
`POST /api/recharge/page`（`current=1&size=50`）翻到该 `orderNo`：
```
rechargeCard=null  rechargeVoucher=null  status=1  totalAmount=10.1
```

## 4. 正常凭证提交
```http
POST /api/recharge/saveVoucher HTTP/1.1
Content-Type: application/x-www-form-urlencoded

orderNo=R<...>&rechargeCard=5171012345678901&rechargeVoucher=https://img.<img域>/202611/<uuid>.svg
```
→ `200 / 72B`
```json
{"code":0,"traceId":null,"message":"Success","data":null,"succeed":true}
```
回读 `page`：`rechargeCard="5171012345678901"`、`rechargeVoucher="https://img.<img域>/..."`（原样），`status` 仍 1、`totalAmount` 仍 10.1；`GET /api/user/info` 的 `balance`、`yubaoAmount` 与 `GET /api/game/gameOut` 全部零变化。

## 5. 主判据：服务端零格式校验（非法值覆盖）
```http
POST /api/recharge/saveVoucher HTTP/1.1
Content-Type: application/x-www-form-urlencoded

orderNo=R<...>&rechargeCard=notadigit-51710&rechargeVoucher=not-a-url-51710
```
→ `200 {"code":0,"traceId":null,"message":"Success","data":null,"succeed":true}`

回读 `page` 同单：
```
rechargeCard="notadigit-51710"  rechargeVoucher="not-a-url-51710"   （覆盖上一发正常值，原样落库）
```
⇒ 前端 `/^[0-9]{13,19}$/`（卡号）与图片 URL 约束**仅存在于客户端**；服务端不校验格式、不校验白名单、不校验 URL 可达性、不校验来源。

## 6. 跨通道对照（排除单通道特例）
在 `id=32`（`viewType=0`，链上地址模式，`min 10`）新建一单，重复第 4/5 步：同样 `code:0`、同样原样持久化，`status` 仍 1、`totalAmount` 10.1、余额 0。
⇒ 这是 `saveVoucher` 的通用行为，不是 id=36 独有。

## 7. 判据表
| 观察 | 结论 |
|---|---|
| 非法 `rechargeCard`/`rechargeVoucher` 提交后回读为 null 或保持旧值 | 服务端有格式/白名单校验 → 本结论不成立 |
| 非法值回 `code:0` 且回读原样覆盖旧值 | **零服务端校验成立** |
| `online_pay` 回 code:500 且 `getLastOrder` 能取到 orderNo | 静默建单成立（失败回执 ≠ 未落库） |
| `saveVoucher` 回 code:0，但 `status` 仍 1、`balance/gameOut/yubaoAmount` 全为 0 | **仅凭证字段落库，入金未闭环** |
| 换通道（id=32）同样成立 | 通用行为，非单通道特例 |

## 8. 影响边界（如实声明，别升级过头）
- **已坐实**：凭证字段无任何服务端校验且真实持久化，可反复覆盖；与"saveVoucher 仅按 orderNo 寻址、不校验订单归属"叠加，任何有效会话都能对自己（乃至他人，若归属校验缺失成立）订单写入任意凭证材料，形成"伪造入金材料被系统采信"的落库级链路。
- **未坐实**：没有后台审核权限，无法证明后台会按该字段自动/人工入账；实测 `status` 全程 1、余额零变化，**入金闭环未打通**。因此定 **medium**；若后续拿到"凭证 → 入账"的证据应升 high。
- 凭证字段是自由文本，也可能被用于 XSS/钓鱼（`rechargeVoucher` 存 URL，后台若直接渲染成 `<a href>`/`<img src>` 需另行验证）。
- 旁证样本：同批 `page` 40 条历史记录中可见 `rechargeCard="1234567890123456"`、`"9999888877776666"` 等明显测试值早已被落库。

## 9. 失败时的常见原因
1. `orderNo` 不是自己名下或已被置为终态 → 回非 0 业务码；先用 `page`/`getLastOrder` 确认状态为 1（待支付）。
2. 缺 H5 头族（`version`/`client-type`/`tenant`/`langue`）→ 落到参数错误或 401 档，看不到 `code:0`。
3. 用 JSON body 提交 → 部分端点只吃 `application/x-www-form-urlencoded`，字段读不到会报参数错误。
4. 走本机 HTTP 代理 → 响应被改写/拦截；必须 `--noproxy '*'` 或 `trust_env=False`。
5. 只看 `online_pay` 的 `code:500` 就判"建单失败" → 假阴性；务必回读 `getLastOrder`。
6. 用 GET 打 `saveVoucher` → 方法不支持，别据此判接口不存在。

## 10. 证伪条件
- 对同一订单提交明显非法 `rechargeCard`/`rechargeVoucher` 后回读为 `null` 或保持旧值（说明服务端做了格式/白名单校验）→ "零服务端校验、任意字符串落库"不成立。
- 建单 API 回 `code:500` 但 `getLastOrder`/`page` 均查不到该订单 → "静默成功"不成立。