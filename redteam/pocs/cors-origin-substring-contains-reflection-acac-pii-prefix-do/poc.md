# CORS「Origin 子串包含」匹配 —— 任意可注册前缀域跨源读取 PII

## 一句话结论

CORS 中间件用 **子串包含**判断（`Origin` 里含主域字符串即放行），而不是精确 host 或后缀边界，
于是 `https://not<主域>` 这类**前缀拼接域**被原样反射进 `Access-Control-Allow-Origin`，
同时下发 `Access-Control-Allow-Credentials: true`；预检还**原样反射任意请求头**。
验证者注册/控制该域后，即可在受害者浏览器里带 Cookie 跨源读取 `/api/v1/account/profile`
的 `email` / `referralCode` 等真实 PII。

## 前置条件（含边界，务必如实转述）

1. 目标的会话/鉴权走 **Cookie**（本例 `Cookie: token=<会话token>`）。若走 Bearer 头，ACAC:true 无实际意义。
2. 受害者浏览器中存在该 Cookie。
   **本实例的重要边界**：全站无 `Set-Cookie` 投放点、前端 257 个 chunk 零 `document.cookie`，
   即站点自身不下发该 cookie ⇒ **跨源读取还依赖一个外部 cookie 植入原语**（XSS / 中间人 / 子域接管等）。
   没有植入原语时，本条只证「CORS 配置缺陷 + 任意可注册域被信任」，不能写成"已可窃取"。
3. 一个 Origin 含主域子串且**由验证者控制**的域名。首选未注册可注册域（本例 `not<主域>`，
   RDAP 404 证实可注册；`my<主域>` 同理），不要抢注他人商标域。
4. 直连通道：`curl -sk --noproxy '*'` 或 `--resolve <host>:443:<origin_ip>`；走代理会改写/剥离 Origin。

## 匹配模型判别矩阵（先分清是「子串」还是「后缀通配」）

| Origin | 子串包含 | 后缀通配（`*.<主域>`） | 精确白名单 |
|---|---|---|---|
| `https://<主域>` | 反射 | 反射 | 反射 |
| `https://not<主域>` | **反射 ← 子串特征** | 不反射 | 不反射 |
| `https://<主域>.evil.example` | 反射 | 不反射 | 不反射 |
| `https://evil.<主域>` | 反射 | 反射 | 不反射 |
| `https://evil.example` | 不反射（阴性对照） | 不反射 | 不反射 |

只有 `not<主域>` 那一格反射、而 `evil.example` 不反射，才能把根因锁定为"子串包含"。

## 复现（四步 + 多信道）

### ① 主判据：带凭据跨源读真实 PII
```
GET /api/v1/account/profile HTTP/1.1
Host: <target-host>
Cookie: token=<有效会话token>
Origin: https://not<主域>
```
期望：
```
HTTP/1.1 200 OK
access-control-allow-origin: https://not<主域>
access-control-allow-credentials: true
Vary: Accept-Encoding            ← 注意：没有 Vary: Origin（缓存键设计缺陷旁证）

{"data":{"email":"<真实邮箱>","referralCode":"<真实推荐码>", …},"errcode":0}
```
判据：ACAO **逐字回显**攻击者 Origin + ACAC 为 `true` + 响应体是真实业务数据（不是错误码/空壳）。

### ② 预检：验证写方法与自定义头同样被放行
```
OPTIONS /api/v1/balance/get HTTP/1.1
Origin: https://not<主域>
Access-Control-Request-Method: POST
Access-Control-Request-Headers: authorization,content-type,x-arbitrary-evil
```
期望：`200` + `access-control-allow-origin: https://not<主域>` + `access-control-allow-credentials: true`
+ `access-control-allow-headers: authorization,content-type,x-arbitrary-evil`（**任意头原样反射**）。
这决定"能否跨源发起带自定义头的写操作"，影响远比只读大。

### ③ 阴性对照（必做，否则无法定位根因）
```
GET /api/v1/account/profile   Origin: https://evil.example
```
期望：`200` 但**无** `access-control-allow-origin` / **无** `access-control-allow-credentials`。

### ④ 可达性：验证者能否真的拿到这个域
```
GET https://rdap.publicinterestregistry.org/rdap/domain/not<主域>
```
期望 `{"errorCode":404,"title":"Object not found"}` = 未注册、可自由注册。
**落库/报告必须带查询日期**：域名被抢注后此结论即失效（见证伪条件）。

### ⑤ 多信道一致性
同一 Origin 分别打：`www.<主域>`、CDN/托管前端域（本例 AWS Amplify 域）、以及**源站 IP**
（`curl --resolve <host>:443:<origin_ip>`）。三处返回同一 ACAO/ACAC 才说明缺陷在应用层而非某一层网关。
实测三信道一致（200/355B、ACAO+ACAC:true）。

## 影响

- 任意控制 `*<主域>` 或 `<主域>*` 形态域名的第三方，可在受害者浏览器上下文里**读取**该 API 的
  带凭据响应（PII：email、referralCode 等），预检显示**写方法也可跨域调用**。
- 前提是受害者已有会话 Cookie（见前置第 2 条）；本条不单独构成"账号接管"。

## 失败时的常见原因

1. **200 但无 ACAO/ACAC** → 不是反射型；改测后缀通配或精确白名单，不要硬套本条。
2. **ACAO 回显但 ACAC 缺失/false** → 只能读匿名数据，降级为 low/informational。
3. **所有 Origin 都反射，包括 evil.example** → 是 `ACAO:*` 型（更宽），不是子串匹配；写得通但优先按通配记。
4. **不同 Origin 拿到同一 ACAO 值** → 边缘/CDN 把响应缓存住了；用唯一随机 Origin 头（`X-Probe: <rand>`）复测。
5. **走代理测全阴性** → mitm 代理会剥离/改写 `Origin`，必须 `--noproxy '*'` 直连。
6. **只有 OPTIONS 通、实际 GET 不带 ACAO** → 预检与响应头由不同中间件生成，需按真实数据端点判定。

## 证伪条件

1. 这些 Origin 请求不再返回 `Access-Control-Allow-Origin`，或 `Access-Control-Allow-Credentials`
   变为 `false`/缺失；
2. `not<主域>` 已被注册且非我方可控（RDAP 不再是 404）；
3. 响应体不含真实用户数据（仅错误码/空壳）——则只有配置缺陷，无泄漏实证。