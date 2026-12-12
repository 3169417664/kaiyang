# simulateCustomer demo 账户余额自助上调（改余额 + 自回读闭环）

目标：`https://open.wetradefx-cn.com`（业务 API 域；前端在 portal2 域）
入口：`PUT /crm/front/simulateCustomer/login/deposit`

## 1. 前置条件

1. 一个已登录的普通客户会话，需带全套头：
   - `Authorization: Bearer <token>`
   - `deviceid: <device_id>`
   - `language: en`
   - `Origin: https://portal2.wetradefx-cn.com` / `Referer: https://portal2.wetradefx-cn.com/`
   - 签名三件套 `x-timestamp` / `x-nonce` / `x-signature`
2. `device_secret`：登录态里与 `deviceid` 成对下发（前端 localStorage / 登录响应），签名密钥。
3. 该账号名下至少一个 demo 账户；没有可先自助开（`login/add`，最小入金由 `init` 下发，本次为 10000）。
4. 直连源站：Python 用 `proxies={"http":None,"https":None}`，curl 用 `--noproxy '*'`；本地代理会造成回包污染与假阴性。

## 2. 签名算法（关键，错一处即 401/签名失败）

```
msg = "\n".join([METHOD.upper(), url_path, str(ts_ms), nonce, device_id])
sig = base64url_nopad( HMAC_SHA256(key=device_secret, msg) )
headers: x-timestamp=ts_ms, x-nonce=nonce, x-signature=sig
```

`url_path` 为不含域名的路径（含 query 时以实际抓包为准，先复现一条已知 GET 对齐）。

## 3. 复现步骤（按序执行，全部同一会话）

### 3.1 确认身份（基线）

```
GET /crm/getCustomerInfoByToken
→ 200 {"code":0,"data":{"id":<userId>, ...}}
```

### 3.2 取开户参数（服务端下发的入金面值，不要猜）

```
GET /crm/front/simulateCustomer/init?platformName=MT4
→ 200 {"code":0,"data":{"defaultLever":"500",
        "depositList":[10000,50000,100000,...,1000000],
        "leverList":["100","200","300","400","500"], ...}}
```

### 3.3 自助开立 demo 账户（可选，已有 demo 号可跳过）

口令用前端 bundle 内的 RSA 公钥做 PKCS#1 v1.5 加密，base64 后提交：

```
POST /crm/front/simulateCustomer/login/add
Content-Type: application/json;charset=UTF-8

{"applyLever":"500","isFloat":false,"swap":false,"currency":"USD",
 "mainPassword":"<base64(RSA_PKCS1v15(pwd))>",
 "readPassword":"<同>","platformName":"MT4","deposit":10000}

→ 200 {"code":0,"data":<内部申请id>,"success":true}
```

### 3.4 取余额基线 B0（读侧按会话过滤）

```
GET /crm/front/simulateCustomer/login/list
→ 200 data=[{"login":<LOGIN>,"platformName":"MT4","server":"DEMO",
             "currency":"USD","lever":500,
             "balance":10000.0,"equity":10000.0,"isSimulate":true}]
```

判据：开户前该列表为空，开户后只出现本账号的号 → 读侧有归属过滤。

### 3.5 调余额（核心）

```
PUT /crm/front/simulateCustomer/login/deposit
Content-Type: application/json;charset=UTF-8

{"login":<LOGIN>,"deposit":1}

→ 200 {"code":0,"success":true}
```

### 3.6 同会话回读（唯一的成立判据）

```
GET /crm/front/simulateCustomer/login/list
→ 200 data=[{"login":<LOGIN>, ..., "balance":10001.0,"equity":10001.0,"isSimulate":true}]
```

`balance == B0 + deposit` 精确成立才算闭环；只拿到 `{"code":0}` 或列表数值不变均不成立。

## 4. 辅助对照（可分辨这条口子属于哪条资金通道）

- `GET /crm/front/customerLogin/list` → 只覆盖实盘账号；demo 号不出现在这里。
- `findLoginByUserForCapital` 相关读接口 → 只返回 sentinel `login=-1`，不含 demo 号。
- `isSimulate` / `server:"DEMO"` / `systemServerName:"WeTrade-Demo"` 是判定「模拟资金」还是「实盘」的字段，别混。

## 5. 失败常见原因

| 现象 | 原因 |
|---|---|
| 401 / 签名错误 | 缺 deviceid、nonce 复用、ts 用了秒而非毫秒、用错 device_secret、path 与签名串不一致 |
| login/list 返回空 | 该账号名下还没有 demo 号（先 login/add），或读侧按用户过滤（正常） |
| deposit 返回 code!=0 | 金额不在允许范围 / 该 login 非会话归属 / 该账户非 simulate |
| deposit 200 但余额不变 | 改的不是本账号可见的 login；或该号属于实盘通道（本条只覆盖 DEMO） |
| 抓包拿到代理页 | 没加 `--noproxy '*'` |

## 6. 影响边界（写报告必须带）

- 实测面：`isSimulate=true` 的 DEMO 账户（模拟资金，无实际资金价值），严重度 low。
- 写侧是否校验 `login` 归属：**本轮未验证**（约束要求不向任何第三方 login 写入），只能列为潜在风险，不得写成实锤。
- 读侧 `login/list` 已确认按会话过滤（开户前空、开户后仅本账号），所以不要把它当作跨用户 IDOR 证据。
- 本条的价值是给出「资金写接口校验模型可被普通会话直接驱动」的实测样板，复用时应把同族接口（deposit / withdraw / adjustment / transfer）逐个按同一闭环判据试：改前 B0 → 写 → 同会话回读 == 预期值。
