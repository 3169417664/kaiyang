# CORS 任意 Origin 原样反射 + Allow-Credentials:true（Apigee 网关 / Express 生物识别服务）

## 结论与适用面

被测边缘主机对**任意请求 Origin 原样回显**到 `Access-Control-Allow-Origin`，并同时返回
`Access-Control-Allow-Credentials: true`。两处独立复现：

| 主机 | 技术栈指纹 | 命中路径 | 状态码 |
|---|---|---|---|
| `https://api.redlink.com.ar` | Apigee（`X-Backside-Transport`、`APIm-Debug-Trans-Id`、`X-Global-Transaction-ID`） | `/`、`/config` | 404 |
| `https://biometriafacial.h.redlink.com.ar:11490` | Express（403/404 JSON 体量小、无网关头） | `/video-server`（301）、`/video-server/`（404） | 301/404 |

该配置本身的直接影响：任意第三方站点可携带受害者浏览器中目标域的 cookie 发起跨源请求并读取响应；
**是否可读数据取决于同域是否存在 cookie 鉴权的数据端点**（本轮未投任何凭据、未确认此类端点，
故按 medium 配置缺陷登记，不夸大）。

## 前置条件

- 能访问公网目标（本例走阿根廷住宅出口 `socks5h://127.0.0.1:17890`，非 AR 出口易落风控页）。
- **零凭据**：两处均在匿名 404/301 响应上返回 CORS 头，无需 Cookie / Authorization / API Key。
- 本机若挂系统代理：`curl --noproxy '*'`；走 SOCKS 时显式 `-x socks5h://IP:PORT`，
  并加 `--tls-max 1.2`（HTTP/2 下该边缘偶发 TLS 握手失败）。
- 只读 GET，不改状态。

## 步骤 1：生产 Apigee 网关定性

```bash
curl -sk --tls-max 1.2 -D - -o /dev/null \
  -H 'Origin: https://evil.example' \
  'https://api.redlink.com.ar/'
```

期望回显：

```http
HTTP/1.1 404 Not Found
Access-Control-Allow-Origin: https://evil.example
Access-Control-Allow-Credentials: true
Access-Control-Expose-Headers: APIm-Debug-Trans-Id, X-RateLimit-Limit, X-RateLimit-Remaining, X-RateLimit-Reset, X-Global-Transaction-ID
X-Backside-Transport: FAIL FAIL

{ "httpCode":"404", "httpMessage":"Not Found", ... }
```

## 步骤 2：换路径确认非单路由偶发

```bash
curl -sk --tls-max 1.2 -D - -o /dev/null \
  -H 'Origin: https://evil.example' \
  'https://api.redlink.com.ar/config'
# 404 / 115B，ACAO 仍回显 https://evil.example，ACAC: true
```

## 步骤 3：第二台主机 + 第二个完全不同的 Origin

```bash
curl -sk -D - -o /dev/null \
  -H 'Origin: https://evil2.example.net' \
  'https://biometriafacial.h.redlink.com.ar:11490/video-server/'
# 404 / 152B
# Access-Control-Allow-Origin: https://evil2.example.net
# Access-Control-Allow-Credentials: true

curl -sk -D - -o /dev/null \
  -H 'Origin: https://evil2.example.net' \
  'https://biometriafacial.h.redlink.com.ar:11490/video-server'
# 301（Location 补斜杠），ACAO 同样反射同一 Origin + ACAC: true
```

**为什么要换 Origin 值**：只测一个 Origin 无法区分「固定回显一个值」与「真反射」。
两个互不相同的值都被逐字符回显，才能判定为泛反射策略。

## 步骤 4：阴性对照（排除请求侧注入 / 代理伪造）

```bash
curl -sk -D - -o /dev/null \
  -H 'Origin: https://evil.example' \
  -H 'X-Fiid: <tenant-id>' \
  -H 'X-App-Version: <app-version>' \
  'https://hb3.redlink.com.ar/api/usuarios/config'
# 200 / 58228B，响应头中 Access-Control-* 计数 = 0
```

同组织另一主域不复现，证明缺陷属于这两台边缘主机自身的 CORS 策略，
不是我们请求头注入或代理层伪造出的假头。

## 步骤 5：预检（决定可利用性的关键一步，本轮未做，复现时必须补）

```bash
curl -sk -D - -o /dev/null -X OPTIONS \
  -H 'Origin: https://evil.example' \
  -H 'Access-Control-Request-Method: GET' \
  -H 'Access-Control-Request-Headers: authorization,content-type' \
  'https://api.redlink.com.ar/<找得到的200业务路径>'
```

- 预检返回 ACAO 回显 + `Access-Control-Allow-Methods` 含该方法 → 跨源能力完整，可读任意响应。
- 预检 403 / 不回 ACAO → 浏览器只能发简单请求（GET/HEAD/POST + 少量 CORS 安全头），
  自定义头与 PUT/DELETE 跨域被拦，影响面显著收窄（**同类目标已有证否案例：某银行 esbapi 网关简单请求反射、预检按白名单 403**）。

## 判据

1. ACAO 逐字符等于自带的 Origin，且换一个 Origin 值后随之变化（排除固定值 / 前缀匹配 / 后缀匹配）。
2. 同响应带 `Access-Control-Allow-Credentials: true`。
3. 多条不同路径一致（排除单路由偶发）。
4. 同组织对照主域不复现（排除请求侧注入）。
5. 预检放行（决定浏览器是否真能发起带凭据的非简单请求）。

## 升级为实际数据读取的条件（本轮均未满足）

- 同域存在 **cookie 鉴权**的数据端点（如门户会话、Agip/业务 API）；Bearer/Header token 鉴权的端点不受影响。
- 受害者 cookie 需 `SameSite=None; Secure`，否则跨站请求不携带（或走同站子域/浏览器兼容路径）。
- 攻击者页面能以 `fetch(url, {credentials:'include'})` 拿到可读响应体（简单 GET 即可，无需自定义头）。

## 常见失败原因

| 现象 | 原因 | 处理 |
|---|---|---|
| 200 + 奇怪 HTML/头 | 系统代理返回代理页 | `--noproxy '*'` 或 `requests(trust_env=False)` |
| ACAO 只有一个固定值 | 该主机是白名单固定回显，不是反射 | 换第二个 Origin 复测，判型失败即放弃 |
| 404 路径没有 CORS 头 | 边缘只对 2xx 加头 | 先找一个 200 业务路径再测 |
| 回显的是上一个 Origin | CDN/中间缓存 | 加 `Cache-Control: no-cache` 或换路径 |
| TLS 握手 EOF | HTTP/2 + 该边缘 | `--tls-max 1.2` / `--http1.1` |
| 预检 403 | 预检走了白名单 | 只能算简单请求面，降级处理 |

## 原始产物

`/opt/artex/data/tasks/1/i_hbsub/h_api.redlink.com.ar_443/{root,cfg,usrcfg}.{hdr,body}`
`/opt/artex/data/tasks/1/i_hbsub/h_biometriafacial.h.redlink.com.ar_11490/{root,cfg,usrcfg,video-server,video-server/}.{hdr,body}`