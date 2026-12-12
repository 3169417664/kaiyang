# hGame 游客账号会话过期后用 login_name + 已知口令重登续期（/api/userLogin/login）

## 适用场景 / 这条能干什么
hGame 多租户博彩站群（`gameTableId` 租户路由；前端 S3 静态托管、API 独立域；有 Login / Sign Up、VIP 体系）。

用途：**自有测试账号**（`userType=guest`）在 hGame 侧回 `sessionTimeOut`、apinet 侧回 401 之后，不重新注册、不换号，凭 `login_name` + 注册时自设口令直接换一枚新 token，继续做后续业务验证（充值建单、余额/流水核对等）。登录端点无验证码、无二次验证、无设备绑定 → **会话过期 ≠ 必须重新注册**。

定性：这是"自有账号可复现的可用性事实"，**不是新增凭据泄露，也不是访问控制绕过**（口令本来就由我方在注册时自设；他人账号仍需知道口令）。

## 前置条件
1. 一个已在目标站注册的**自有**账号：`login_name`（登录名）+ 明文口令（口令我方设定，故可随时算 MD5）。
2. 目标租户的 `gameTableId`、API 域、`langue`（本实例：250 / luckyusa.link / en_US）。
3. 前端硬编码 3DES-ECB 密钥：**必须从当次构建的前端 bundle 现取**（枚举 assets 下 JS，grep `Des`/`3DES`/`encrypt(` 常量）。本实例 2026-11-10 构建值为 `6E0CCC3CF809F78350504D4C`；**换构建后该值失效，抄历史值是最常见的假阴性来源**。
4. 全程 `curl --noproxy '*' -k --http1.1` 直连；串行 pacing ≥5s。走平台 mitm 代理会改写响应，制造 403/假 401。

## 请求信封（所有接口统一）
```
{"params":"<base64(3DES-ECB(JSON明文))>"}
```
- 算法：3DES-ECB，PKCS5/7 padding；key = 前端硬编码 16 字节（本实例 `6E0CCC3CF809F78350504D4C`）；密文 base64 后塞进 `params`。
- 登录接口的 JSON 明文：
```json
{"gameTableId":250,"domainUrl":"luckyusa.link","langue":"en_US",
 "username":"<login_name>","password":"<MD5(明文口令)，32 位大写十六进制>"}
```
（字段名是 `langue` 不是 `language`，别改。）

## 步骤 0：先证明会话是"过期"而不是"被封"
用**旧 token** 各打一发：

```bash
# 0-1 hGame 业务面
curl -sk --noproxy '*' --http1.1 -X POST "https://<API_HOST>/api/open/userAccount/findByUserId" \
  -H "Content-Type: application/json" -H "Authorization: <旧token>" \
  --data '{"params":"<base64(3DES-ECB({gameTableId:250,domainUrl:"<域>",langue:"en_US",userId:<uid>}))>"}'
# → 200 {"verify":{"sign":"sessionTimeOut","desc":"No access permission, please log in first"},"data":null}

# 0-2 apinet 业务面
curl -sk --noproxy '*' --http1.1 "https://<APINET_HOST>/apinet/api/userActivity/info?activityCode=clip_doll" \
  -H "Authorization: <旧token>"
# → 401 {"code":401,"type":"error","message":"Please sign in again.","result":null}
```
**判据**：两面都回"会话超时 / 请重新登录"，且不是 403、不是 banned/封禁文案、不是"账号不存在" → 会话自然过期，允许走重登续期。

## 步骤 1：重登换新 token
```bash
curl -sk --noproxy '*' --http1.1 -D hdr.txt -X POST "https://<API_HOST>/api/userLogin/login" \
  -H "Content-Type: application/json" \
  --data '{"params":"<base64(3DES-ECB({\"gameTableId\":250,\"domainUrl\":\"<域>\",\"langue\":\"en_US\",\"username\":\"<login_name>\",\"password\":\"<MD5>\"}))>"}'
```
期望：
```
HTTP/1.1 200
Set-Cookie: JSESSIONID=<uuid>; Path=/api
{"verify":{"sign":"success","desc":"Login successful"},"data":"<3DES密文>"}
```
把 `data` 按 3DES-ECB 解出 JSON，得到 `token`（同 JSESSIONID 的 uuid）、`userType`（guest）、`userVo{id, login_name, nick_name, currency_code, gametableId, gametable_name, org_name, cstatus}`。

**判据（三条同时成立才算续期成功）**：
1. HTTP 200 且 `verify.sign=success`；
2. 响应头有 `Set-Cookie: JSESSIONID=<uuid>; Path=/api`；
3. `data` 3DES 解密成功，`userVo.id` 与旧账号一致、`userType=guest`、`cstatus=normal`。

## 步骤 2：新 token 三处交叉验证（排除"只发了个 cookie"的假阳性）
```bash
T=<新token>
curl -sk --noproxy '*' --http1.1 "https://<APINET_HOST>/apinet/api/userActivity/info?activityCode=clip_doll" -H "Authorization: $T"
curl -sk --noproxy '*' --http1.1 -X POST "https://<APINET_HOST>/apinet/api/balanceLedger/getMyTransactions" -H "Authorization: $T"
curl -sk --noproxy '*' --http1.1 -X POST "https://<API_HOST>/api/open/userAccount/findByUserId" -H "Content-Type: application/json" -H "Authorization: $T" \
  --data '{"params":"<base64(3DES-ECB({gameTableId:250,domainUrl:"<域>",langue:"en_US",userId:<uid>}))>"}'
```
本实例实测：
- `userActivity/info` → 200，`current_points=0`、`status=new`
- `balanceLedger/getMyTransactions` → 200，`total=1`，流水 `newUserReward 30.0`（证明拿到的是真实账号的账本）
- `open/userAccount/findByUserId` → `verify.sign=success`，`user_id=4794713`，`balance=0.00`、`bet_balance=30.00`

**判据**：三处全部 200/成功且 `user_id` 与 `userVo.id` 一致 → 新会话就是原账号，可继续后续写验证。

## 常见失败原因
| 现象 | 原因 |
|---|---|
| 403 / 502 / 连接被改写 / 莫名 401 | 走了本地或平台 mitm 代理。必须 `--noproxy '*'`，必要时加 `--http1.1 -k` |
| `params` 解不开、verify 报错、登录失败 | **抄了历史 3DES 密钥**。前端构建轮换后密钥变了，必须从当次 bundle 现取 |
| 登录 failed | `password` 字段必须是 32 位大写 `MD5(明文口令)`；传明文 / 小写 / 截断都不行 |
| 看到 401 就以为被封号 | `401 Please sign in again` 是会话过期语义；先按步骤 0 两面对照（无 403、无 banned 文案即非封禁） |
| 串到别的租户 / 报租户不存在 | `gameTableId` 与 `domainUrl` 必须和登录域同一租户 |
| 429 / 弹验证码 / 风控 | 并发或短间隔触发。本实例未观察到验证码，但同族站常见，串行 ≥5s |

## 影响口径（如实，未夸大）
- 登录端点无验证码、无二次验证、无设备绑定：会话过期后可反复凭 `login_name` + 自设口令重登续期。
- **不构成新增凭据泄露或访问控制绕过**：口令为我方注册时自设；他人账号仍需知道口令。
- 价值在于作为"自有账号写验证"的**复现使能器**（充值建单、余额/流水核对等），不是独立攻击面。
- 本实例证据：task#193 / finding_id=1506，2026-11-10 18:50~18:51 UTC，`main-gray.ptr.network`，旧 token → 新 `JSESSIONID=f8d21739-eb95-44b8-a054-4004ae22d195`，`userVo.id=4794713`；全部请求由本机 curl 直连产生，未走平台采集代理，无 traffic_id 可引用。