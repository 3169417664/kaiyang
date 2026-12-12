# WG-lobby 系 /hall/api/member/** staticOnly 认证链被 Geetest 设备风控挡死

## 结论（先看这段）

- 接口确实**不需要登录态**（staticOnly），匿名 HTTP 200 可达，JSON 体也确实进到了业务字段校验层；
- 但服务端强制校验 **Geetest 设备 token（riskDevice）**，脚本侧拿不到真实设备 token 就**恒定**返回 `{"code":2006,"msg":"参数异常"}`；
- 因此纯静态拼参数（包括伪造 geeToken、补 x-timestamp、换 chipher 加密体）**全部无效**，单靠 curl 拿不到会员 token。
- 站点 `loginDeviceVerify=1` 时风控是服务端生效的，不是前端摆设。

## 前置条件

1. **必须直连**：`curl --noproxy '*'`。经代理会打到另一套网关/风控行为，判据失真。
2. 站点头（缺一即进不了业务层）：
   `x-data-mode: plain`（或 chipher）、`siteCode: <站点码>`、`currency: <币种>`、`domain: <站域>`。
3. 一个游客 token（未授权下发）：
   `GET /hall/api/gohal/getSysInfo?now=<ts>&os_type=1` → `data.token`，下文记作 `<guest_token>`。

## 复现步骤

### 1. 取游客 token，确认链路可用

```bash
curl -sk --noproxy '*' \
  -H 'x-data-mode: plain' -H 'siteCode: 2778' -H 'currency: CNY' -H 'domain: k8h5g64gf74.nexinfrax.com' \
  'https://k8h5g64gf74.nexinfrax.com/hall/api/gohal/getSysInfo?now=1&os_type=1'
# → HTTP 200 {"code":1,"msg":"返回成功","data":{"token":"<guest_token>", ...}}
```
同时从响应里取 `geetestDeviceAppId`（本环境为 `9ia4hndgblg9xihxcwgdjt9ztg8sjwaf`）。

### 2. 空体探层（关键判据，勿跳过）

```bash
curl -sk --noproxy '*' \
  -H 'x-data-mode: plain' -H 'siteCode: 2778' -H 'currency: CNY' \
  -H 'content-type: application/json' \
  --data-raw '{}' \
  https://k8h5g64gf74.nexinfrax.com/hall/api/member/temporaryAccountLogin
# → HTTP 200 {"errorCode":41032006,"code":2006,"msg":"clientType is a required field"}
```
出现 `xxx is a required field` = **体已进业务字段校验层**（不是网关拦截），此时才值得逐字段迭代。

### 3. 补齐业务字段 —— 仍然 2006

```
POST /hall/api/member/temporaryAccountLogin HTTP/1.1
Host: k8h5g64gf74.nexinfrax.com
x-data-mode: plain
siteCode: 2778
currency: CNY
content-type: application/json

{"domain":"k8h5g64gf74.nexinfrax.com","clientType":5,"loginId":"<32位hex>","deviceHash":"<device hash>","os_type":1,"deviceOsType":1,"deviceModel":"Windows","platformType":"1001","operationId":"","pkgId":"","fromClub":2,"networkType":"4g"}
```
→ `HTTP 200 {"errorCode":41032006,"code":2006,"msg":"参数异常"}`

### 4. 加设备头 —— 错误码变化，说明头被解析

加 `token: <guest_token>`、`timestamp: <unix>`、`x-device: Windows-chrome`、`x-request-id: <uuid>`：

→ `HTTP 200 {"errorCode":41002006,"code":2006,"msg":"参数异常"}`
（`41032006` → `41002006` 的变化证明 token/设备头确实被服务端解析，剩余缺口就是 **riskDevice 签名值**。）

### 5. 静态伪造签名 —— 全部无效

以下 20+ 组合逐条试过，响应恒定不变：

| 变量 | 试过的取值 |
|---|---|
| body `geeToken` | `disabled` / `unknown` / 伪造 hex / 空 |
| `x-timestamplen` + `x-timestamp` | `1` + `0,0,0`（sdk,token,total 三元组） |
| `x-behavior` | 有/无 |
| `captcha` | 有/无 |
| `x-data-mode: chipher` 加密体 | AES-128-CBC，key=`md5(token+md5(token))[2:18]`，iv=`5421698523412578` |

### 6. 阳性对照（用来排除「是不是头/网关写错了」）

同一个 `<guest_token>`、同样 chipher 体打另一接口：

```bash
POST /hall/api/finance/upload/presigned/urls
```
→ `HTTP 200` 并解出 `{"code":1,"data":[{"path":"/external-upload/...&x-oss-signature=..."}]}`

**200 = 网关、头、token、加密模型全部正确，卡点唯一：风控签名值。**

## 风控实现（逆向自前端 optimized-chunk-auth-services.<hash>.js）

```js
static async withRequestConfig(e = {}) {
  const { token: n, sdkDuration: r, tokenDuration: i, totalDuration: a } = await this.getToken();
  const s = c => [`${r}`, `${i}`, `${a}`];
  const l = { "x-timestamplen": 1, "x-timestamp": s };
  return fe(e, { headers: (u || !this._id) ? {} : l, data: { geeToken: n || 'unknown' } });
}
```
- `getToken()` 依赖 `/libs/rc/gt@5/gt.js`（Geetest v4 SDK），appId 取站点下发的 `geetestDeviceAppId`；
- 判定：**必须真正执行 Geetest SDK 生成设备 token**，或改走浏览器（Playwright 等）驱动取 token 后重放；静态伪造/写死一律无效。

## 失败时的常见原因

| 现象 | 原因 |
|---|---|
| 请求超时/回网关页 | 没加 `--noproxy '*'` 直连 |
| 400/403 或直接 2006 且空体也不报 required field | 缺 `x-data-mode` / `siteCode` / `currency` / `domain` 站点头 |
| 空体就报 required field，补全后仍 2006 | 就是本文的风控结论，别再堆参数 |
| 加了 token 头错误码变 41002006 但仍 2006 | 头被解析、风控仍未过，属于正常中间态 |

## 适用面 / 同类接口

同网关同站点头下，以下接口同样 staticOnly 匿名可达、同样被同一风控挡：
`/hall/api/member/getFastLogin`、`/hall/api/member/check/cpf`、
`/hall/api/member/user/notLogin/getAccountVerifyList`、
`/hall/api/member/user/notLogin/resetPassVerify`。
拿到风控 token 后，这批接口是「游客 → 低权会员 token → 会员 IDOR / 验证码重置口令」的入口。

## 修复建议（对防守方）

- 风控拒绝应返回独立错误码（如 41xxx），别复用 2006「参数异常」，否则与字段校验失败无法区分；
- `temporaryAccountLogin`、`user/notLogin/resetPassVerify` 加「设备 + IP」双维度频率限制（风控一旦被绕可直接刷号）；
- `check/cpf` 返回脱敏命中结果，避免成为账号枚举面。