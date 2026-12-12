# OKX 白标/镜像交易所：pre-login-info 的 3906 设备令牌门可被匿名满足

## 一、一句话结论

匿名 `POST /v3/users/login/pre-login-info` 在缺 efp 设备头时返回
`168B / {"code":3906,"data":{},"error_message":"We encountered an issue. Please try again"}`
（业务码 3906 = `NEW_DEVICE_TOKEN_EXPIRES_ERROR`，即「新设备令牌」门）。

但这枚「设备令牌」根本不是秘密：**任何未认证访问者打开公开登录页，页面自己就会 `POST /priapi/v1/dis/did`
并附带一整套 efp 头**（`X-Fptoken` 193B ES256 JWT、`X-Fptoken-Signature` 形如 `{P1363}…`、
`X-Request-Timestamp`、`X-Id-Group`、`Devid`）。把这组头原样叠加到上面那条请求（其余头与 body 字节不动），
同一请求立刻变成 `200 / 632B / {"code":0,...}`，并回吐解密后的站点/会话配置。

⇒ **门存在，但门的钥匙挂在门上**：设备令牌门可被匿名满足，不构成任何真实的设备可信性校验。

## 二、影响边界（别夸大，定级 low）

命中后 `data`（reverse→base64）解码为：

```json
{"hasPasskey":false,"userSite":"OKX_GLOBAL","needSwitchSite":false,
 "okEngineLogin":false,"domain":"okx.com",
 "cefiWsDomain":"wspri.okx.com","defiWsDomain":"wsdexpri.okx.com",
 "timestamp":<ms>}
```

- 泄露的是**站点级/会话级公开配置**（站点归属、CEFI/DEFI WebSocket 域、passkey 与切站提示开关），
  这些值前端本来就要拿，机密性损失很小。
- **不是账号状态预言机**：`loginName=admin` 与 `loginName=nosuchuser_xxxx` 的返回**逐字段同构**
  （除 `timestamp` 外完全一致，均 632B / code:0 / hasPasskey=false），无账号存在性/状态差分。
- 真正的问题是**判据失效**：把 3906 当作「请求来自可信新设备」的信任依据时，该判据可被任何人伪造，
  后续凡是复用同一 efp 门做风控/限流的端点都失去意义（本族其他端点未必同源，需各自复测）。

## 三、前置条件

| 项 | 要求 |
|---|---|
| 凭据 | 无（匿名；登录页即可，无需提交表单） |
| 网络 | 直连源站：`curl --noproxy '*'` / Playwright `--no-proxy-server`。走平台 mitm 代理会改写或丢弃该族响应 = 假阴性 |
| 能力 | 能设置任意请求头；能跑真实 Chromium（抓 efp 头最稳的方式）或能观察 `/priapi/v1/dis/did` 的请求头 |
| 频率 | 串行 ≥5s，单入口 ≤50 发；本例 7 发定论 |

## 四、复现（三步定论）

统一形态（换目标只改 host）：

```
POST /v3/users/login/pre-login-info?t=<毫秒时间戳> HTTP/2
Host: www.<白标域>
Content-Type: application/json
X-Site-Info: <reverse(base64({"region":"IE","code":"<站点码>","entity":49}))>
User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) ... Chrome/131.0.0.0 Safari/537.36

{"loginName":"nosuchuser_9z8x7"}
```

### 步骤 0 · 基线（不带 efp 头）——先证明「门在位」

```
HTTP 200, Content-Length: 168
{"code":3906,"data":{},"error_message":"We encountered an issue. Please try again"}
sha16 = b3610e3a6b9cabaf
```

判读：168B + 3906 + 上面那句通用文案 = 设备令牌门（`NEW_DEVICE_TOKEN_EXPIRES_ERROR`）。
注意别和「鉴权失败 / 7002」混淆：本族另有端点回 7002，那是另一类门。

### 步骤 1 · 匿名自取设备令牌

真实 Chromium（headless 即可）打开公开登录页，**零凭据、不填表、不提交**：

```
GET https://www.<白标域>/en-eu/account/login
```

页面自身会发：

```
POST /priapi/v1/dis/did?t=<ms>   → 200 len=4
```

从该请求头上原样抄下同一组（同源、成套、别混用不同页面的）：

| 头 | 形态 |
|---|---|
| `X-Fptoken` | 193B ES256 JWT，header `{"kid":"168338","alg":"ES256"}`，claims `iat / efp / did / cpk` |
| `X-Fptoken-Signature` | `{P1363}<...>`（DER→P1363 转换后的原始 r‖s） |
| `X-Request-Timestamp` | 毫秒时间戳 |
| `X-Id-Group` | 形如 `3121045397440710005-c-11` |
| `Devid` | UUID，形如 `95f728e1-d00f-4570-ba96-9502c906f21a` |

> 抓取技巧：Playwright `page.route` 旁路观察（不改写），或直接读 `page.on("request")` 里的头；
> 纯 curl 复刻签名不可行——`efp` 由浏览器侧指纹算法产生，直接抄真浏览器的整套最省事。
> 这套头 30 分钟内（`iat` 起算）基本可用，实测跨 100 秒仍有效。

### 步骤 2 · 决定性：只加头，不改任何字节

把步骤 1 的五个头叠到步骤 0 的**完全相同**的 URL/query/body/其余头上：

```
HTTP 200, Content-Length: 632
{"code":0,"data":"=0nIMFkQPx0Rfh1SPJiOiUGdpNlclNXdiwCO5cjN1gTOzUDN5cTM6ICctFGdzVWbpRnIsISeVZXRDlUTBZVcSl2Y6F0SZFnS6tWN0E2c3glcUJFTjplWjRFUnF2UlVUTDF2M5gkS00WNGdHTUpGaahVUh5kd6lnb4RjYBpVb6FjZORDMsF2Qs..."}
sha16 = bbbea8adb4488a46
```

解码（与 `X-Site-Info` 同一套混淆：**整体反转 → base64 → JSON**）：

```python
import base64, json
def unrev(s):
    s = s.strip()
    return json.loads(base64.b64decode(s[::-1] + "=" * (-len(s) % 4)).decode())
```

得到前文那段 `hasPasskey / userSite / domain / cefiWsDomain / defiWsDomain / okEngineLogin`。

## 五、判据（阳性 / 阴性）

| 观测 | 判读 |
|---|---|
| 步骤 0 = `168B / 3906`，sha16 `b3610e3a6b9cabaf` | 门在位，基线可用 |
| 步骤 2 = `632B / code:0`，且 body/其余头与步骤 0 逐字节相同 | **阳性**：唯一变量是 efp 头组 ⇒ 3906 就是设备令牌门且被匿名满足 |
| `data` 解码出 `domain` / `cefiWsDomain` / `defiWsDomain` | 强阳性（确认进入登录前置业务逻辑，而非别的成功分支） |
| 步骤 2 仍是 168B/3906 | efp 头过期/不成套（JWT 与 Signature 必须来自同一次 `/priapi/v1/dis/did`）→ 重抓 |
| 步骤 2 返回别的 code（如 7002） | 该端点另有鉴权层，本条不适用，记 negative |
| `admin` 与不存在用户返回同构 | 确认**不是**账号枚举面，别把定级拔高 |

## 六、失败时的常见原因（按顺序排查）

1. **走了代理**：平台 mitm 代理会改写/丢弃该族响应 → 全部假阴性。先 `--noproxy '*'` 复测。
2. **头不成套**：`X-Fptoken` 与 `X-Fptoken-Signature` / `X-Request-Timestamp` 必须同一次 did 请求产生；
   跨页面、跨重启混搭必失败。
3. **令牌过期**：`iat` 起算约 30 分钟窗口（错误码即 `NEW_DEVICE_TOKEN_EXPIRES_ERROR`）；重抓即可。
4. **`X-Site-Info` 算错**：漏「整体反转」或 base64 未补 `=`；解回明文核对 `{"region":"IE","code":"...","entity":49}`。
5. **打了挑战页**：该族按 UA/locale 有 cloaking 与反爬挑战页；响应 ≈8233B 且含
   `alicfw_gfver` / `parm_0` / `onload="check()"` 即作废重试。
6. **拿整段响应做 sha**：`timestamp` 每发必变，必须先 `unrev(data)` 再剔除易变字段归一化。
7. **用了无头但没跑真实浏览器指纹**：`efp` 依赖浏览器环境，建议真 Chromium（`--headless=new` 可用）。

## 七、旁证与边界复核（同一轮一起做，10 分钟内）

- **无副作用对照**：`POST /v3/comp/facialVerification/result` 基线即 `264B / code:35051`（不是 3906 门），
  叠加同一组 efp 头后**逐字节同 sha**（`aa5ab56ca5f6d911`）⇒ efp 头对非本族端点无副作用，
  排除了「加头就乱变」的旁路解释。
- **非同类门对照**：`POST /v3/users/mfa/na/create-session` 叠加同一组 efp 头后仍 `168B / 3906` 同 sha
  ⇒ 该端点另有门（不复用同一判据），别把它算进本条战果。
- **账号差分证伪**：`loginName=admin` 与不存在用户返回完全同构 ⇒ 影响限于站点级配置回显。

## 八、关联面 / 同族可复用点

- 同一站点的 `X-Site-Info` 头（`reverse(base64({"region","code","entity"}))`，无签名、不绑会话）
  可操纵 `pre-login-info` 的 `hasPasskey` / `needSwitchSite`（站点码污染，另一条根因，见同族条目）。
  本条与它**共用同一响应解码器与同一基线字段**，实战中通常一起测、分开报。
- `/priapi` 前缀下的同族主机存在多条零鉴权面（如客服/工单配置），遇到白标镜像站可把
  `/priapi/v1/dis/did` 当作「设备头免费供应商」长期复用：任何需要 efp 头的端点都能先从这里取一套。
- 判定某端点是否运营方自有代码面，仍建议对官方同源做同 body A/B 基线（逐字节同构即证否）。