# 目标
GoFrame 框架写的「token 池管理后台」（产品名 pp，已见 version 2.11.2 / 2.14.1 / 4.11.20），
独立监听在同一个高位端口或同主机的多个高位端口，与主站同源主机。
前端是 Vite 打包的 SPA（任意未知路径统一回落首页 HTML），
但 `/admin-api/**` 是真实 API 前缀（管理端点返回 401 JSON，非 SPA 回落）。

# 版本/指纹
Server: GoFrame HTTP Server
Trace-Id: <32位hex>   # 每个响应都带，便于确认是同一后端

/admin-api/info 返回示例（按代际不同）：
  pp 2.x:  {"demo":false,"name":"pp","version":"2.11.2"}                       # 45B
  pp 2.x:  {"demo":false,"name":"pp","plugin_version":"0.0.10","version":"2.14.1"}
  pp 4.x:  {"device_id":"<uuid>","start_at":"YYYY-MM-DD HH:MM:SS","version":"4.11.20"}   # 105B
→ 4.x 代际新增两个高价值指纹：device_id（实例唯一 ID，可跨端口/跨时间聚合同一实例）
  与 start_at（进程启动时刻 → 连续运行天数与补丁窗口推算）。

# 预登录（pre-auth）白名单面结构（2026-11-11 实测，pp 4.11.20）
JWTAuth 之外恰好三条路由，均为产品设计语义：
  POST /admin-api/login     # 登录
  GET  /admin-api/logout    # 登出
  GET  /admin-api/info      # 实例信息
其余 /admin-api/** 一律 401 {"detail":"Unauthorized"}。

## 三态基线（同类实例判别指纹；长度随实例/构建变化，只认语义）
| 语义 | 状态 | 体积 | md5（本例） |
|---|---|---|---|
| 白名单命中，业务 JSON | 200 | 105B | - |
| JWTAuth 在位 | 401 | 25B | 70d3405642ee5fc6f07bc639396f23ce |
| 未注册路径 / SPA 兜底 | 404 | 13297B | 785496ed4ba0881bc3a85c94fbe30ca6 |

## /admin-api/info 匿名读（主判据）
GET /admin-api/info  （零 Cookie、零 Authorization）
→ HTTP/1.1 200 OK
  Content-Type: application/json
  Server: GoFrame HTTP Server
  Trace-Id: 5068c60560fce6181300803eabe0e569
  {"device_id":"61be9e01-0d98-4bbf-967f-37ef85114a1a","start_at":"2026-10-08 12:12:26","version":"4.11.20"}
→ 逐字段核查仅 device_id / start_at / version 三键：无 token、无密钥、无 DSN、无用户名口令。
→ start_at 可推算连续运行天数（本例 34 天未重启）→ 升级/重启窗口可预测（补丁窗口监测）。
→ device_id 可作跨会话/跨端口设备指纹锚点。

## /admin-api/logout 亦在 JWTAuth 之外（第二判据）
GET /admin-api/logout  （零 Cookie、零 Authorization）
→ HTTP/1.1 302 Found
  Location: /login
  Set-Cookie: tokens-jwt=; Path=/; Expires=Tue, 10 Nov 2026 12:09:35 GMT
  Trace-Id: f7f677595cfce6181100803eb52131df
  body: "Found" (5B)
→ 过期清除型 Cookie，只清调用者自身空 Cookie，对匿名者无状态变化、无副作用。
→ 价值：把 pre-auth 白名单从 2 条扩到 3 条，为「哪条路由漏挂中间件」提供正向对照。
  若 logout 返回 401/404 而非 302→/login，说明该构建白名单结构已变。

## 阴性对照（必做：证明不是全站放行、也不是 SPA 兜底伪装）
GET /admin-api/settings
→ HTTP/1.1 401 Unauthorized
  {"detail":"Unauthorized"}      # 25B, md5=70d3405642ee5fc6f07bc639396f23ce  ← JWTAuth 在位基线

GET /admin-api/zz_rand80746
→ HTTP/1.1 404 Not Found
  <!DOCTYPE html>…               # 13297B, md5=785496ed4ba0881bc3a85c94fbe30ca6  ← Next.js SPA 兜底

同刻批量补充：
  GET  /admin-api/token/1/refresh             → 401/25B 同 md5
  GET  /admin-api/ra                          → 401/25B 同 md5
  GET  /admin-api/set_geminicli_project_id    → 401/25B 同 md5
  POST /admin-api/testing                     → 401/25B 同 md5
  GET  /admin-api/                            → 404/13297B SPA
  GET  /admin-api/generate_license            → 404/13297B SPA
⇒ 仅 info(200 JSON) 与 logout(302→/login) 脱离 401 基线，其余全部被 JWTAuth 拦。

## 证伪条件
- /admin-api/info 返回 401/25B（鉴权在位）或 404/13297B（未注册）→「白名单含 info」不成立；
- /admin-api/logout 返回 401/404 而非 302→/login →「白名单含 logout」不成立。
实测两条均未出现。

## 定级与横向线索
三条 pre-auth 端点均为设计内语义，非中间件漏挂；无写面、未取得身份、无资金影响 → 本面定 low。
价值：device_id 设备指纹锚点、start_at 重启时间窗、version=4.11.20 精确版本指纹。
真正的中间件漏挂面在内部前缀（/token/、/tokens/pool 等，另见 finding 75386 / medium），本条作导航用。

## 构建一致性附注
线上 /debug 自报可执行文件 sha256=c0e1b71d… 与本地归档件 4.11.20（c0b99081…）不一致；
但本构建 logout 仍返回 302→/login，说明 pre-auth 白名单结构可跨构建沿用。
→ 不要把「version 相同」当作「二进制相同」，跨构建结论要用行为判据（302/401/404）复核。

# CORS 缺陷
所有响应（200/400/401）都无条件下发 CORS 头，存在两种形态，必须分别实测、不能互推：
形态 A（弱）：无 Origin 时 Access-Control-Allow-Origin: *，同时 Access-Control-Allow-Credentials: true。
  ACAO:* 与 ACAC:true 同时下发是浏览器规范禁止的组合，带凭据时浏览器会拒绝读取，
  危害低于任意 Origin 反射。
形态 B（强）：请求带任意 Origin → 原样反射进 ACAO 并同时下发 ACAC:true（已实测
  https://evil.example / http://localhost:3000 / null 全部被回显，无白名单校验）；
  401 与预检同样反射，浏览器不因状态码放弃读取。
预检（OPTIONS）无条件放行：Access-Control-Allow-Headers 回显请求头（含 Authorization 与 authorization）、
Access-Control-Allow-Methods: GET,PUT,POST,DELETE,PATCH,HEAD,CONNECT,OPTIONS,TRACE、
Access-Control-Max-Age: 3628800（预检缓存 42 天，且 Allow-Methods 含 CONNECT/TRACE 属过宽）。
危害（仅形态 B 成立）：任意站点（含 sandbox iframe / data: / file: 的 null 源）可带凭据跨域读取后台响应。

# 会话通道与利用边界（未证部分，诚实口径）
前端 JS 用 js-cookie 存取名为 authorization 的 cookie（ja.get("authorization")），
并将该 cookie 值转为 authorization: Bearer <jwt> 请求头。
「已登录管理员在浏览器中 fetch(admin-api/settings,{credentials:'include'}) 读走响应」的前提为：
  ① authorization cookie 为 js-cookie（document.cookie 途径）写入 ⇒ 非 HttpOnly；
  ② /admin-api/settings 返回的配置表单含 admin.username / admin.password / admin.jwt_secret 三字段
     （formKey 字面量存在于前端 chunks/index-*.js）。
「真实受害者凭 authorization cookie 带凭据读到业务 JSON」尚未实测取到业务数据，该步为基于前端源码
（非 HttpOnly + ACAC:true + Origin 反射）与 settings 配置项明文的推断；版本泄露与 CORS 反射本身为直接观测。

# 前端 JS 泄露的完整 /admin-api 管理接口清单
从 /assets/index-<hash>.js（约 1.26 MB）grep 得到：
  /admin-api/login
  /admin-api/dashboard
  /admin-api/settings
  /admin-api/tokens/page
  /admin-api/tokens            (PUT/POST/DELETE)
  /admin-api/tokens/reset_status
  /admin-api/tokens/delete_deactivate
  /admin-api/tokens/clear_limit
  /admin-api/token/{id}/refresh
  /admin-api/change_sora2_plan_type
  /admin-api/set_geminicli_project_id

# 原始验证报文
## 首轮（2026-11-08 20:09-20:10Z，本机直连，未带 Origin）
$ curl -sS -m 12 -D - http://TARGET:8000/admin-api/info
HTTP/1.1 200 OK
Access-Control-Allow-Credentials: true
Access-Control-Allow-Origin: *
Server: GoFrame HTTP Server
{"demo":false,"name":"pp","plugin_version":"0.0.10","version":"2.14.1"}

$ curl -sS -m 12 -D - http://TARGET:8000/admin-api/settings
HTTP/1.1 401 Unauthorized
{"detail":"Unauthorized"}
# /admin-api/tokens/page、/admin-api/logs 同为 401

$ curl -sS -m 12 -X POST -H "Content-Type: application/json" \
       -d '{"username":"admin","password":"admin"}' http://TARGET:8000/admin-api/login
HTTP/1.1 400 Bad Request
{"detail":"账号或密码不正确"}

$ curl -sS -m 12 http://TARGET:8000/admin      # 未知路径回落
200, 618B, <!doctype html> ... (SPA 首页)

## 二轮 CORS 反射实测（2026-11-08 20:16-20:26Z，本机 curl 直连，每请求间隔 ≥1.5s，两次重复一致）
$ curl -sS -k -D - -o /dev/null http://152.53.165.53:8000/admin-api/info          # 无 Origin
→ HTTP/1.1 200 OK / Access-Control-Allow-Origin: * / Access-Control-Allow-Credentials: true

$ curl -sS -k -D - -o /dev/null -H 'Origin: https://evil.example' \
       http://152.53.165.53:8000/admin-api/info
→ Access-Control-Allow-Origin: https://evil.example（原样反射，不再是 *）
  Access-Control-Allow-Credentials: true
  body: {"demo":false,"name":"pp","plugin_version":"0.0.10","version":"2.14.1"}

$ curl ... -H 'Origin: http://localhost:3000'
→ Access-Control-Allow-Origin: http://localhost:3000

$ curl ... -H 'Origin: null'
→ Access-Control-Allow-Origin: null（沙箱 iframe/data:/file: 源可读）

$ curl -sS -k -D - -H 'Origin: https://attacker.test' \
       -H 'Cookie: authorization=FAKE_TOKEN_ABC' http://152.53.165.53:8000/admin-api/settings
→ HTTP/1.1 401 Unauthorized
  Access-Control-Allow-Origin: https://attacker.test
  Access-Control-Allow-Credentials: true
  {"detail":"Unauthorized"}        # /admin-api/logs 同形态

$ curl -sS -k -D - -o /dev/null -X OPTIONS \
       -H 'Origin: https://attacker.test' -H 'Access-Control-Request-Method: GET' \
       -H 'Access-Control-Request-Headers: authorization' \
       http://152.53.165.53:8000/admin-api/settings
→ HTTP/1.1 200 OK，Content-Length: 0
  Access-Control-Allow-Origin: https://attacker.test
  Access-Control-Allow-Credentials: true
  Access-Control-Allow-Headers: Origin,Content-Type,Accept,User-Agent,Cookie,Authorization,X-Auth-Token,X-Requested-With,authorization（回显请求头）
  Access-Control-Allow-Methods: GET,PUT,POST,DELETE,PATCH,HEAD,CONNECT,OPTIONS,TRACE
  Access-Control-Max-Age: 3628800

## 追加实测（2026-11-08 21:00-21:05Z，本机 curl --noproxy '*' 直连）
1) 未认证版本泄露（主判据）—— 与首轮/二轮一致
$ curl -sS -m 12 --noproxy '*' -D - http://152.53.165.53:8000/admin-api/info
HTTP/1.1 200 OK
Server: GoFrame HTTP Server
Trace-Id: 66475bbb902de6182dd0f462a9bbe5b5
Content-Type: application/json
{"demo":false,"name":"pp","plugin_version":"0.0.10","version":"2.14.1"}

2) CORS 任意 Origin 反射 + ACAC:true（带 Origin）—— 与二轮一致
$ curl ... -H 'Origin: https://evil.example' http://152.53.165.53:8000/admin-api/info
HTTP/1.1 200 OK
Access-Control-Allow-Origin: https://evil.example      <-- 原样反射，非白名单
Access-Control-Allow-Credentials: true
Access-Control-Max-Age: 3628800
{"demo":false,"name":"pp","plugin_version":"0.0.10","version":"2.14.1"}

3) null 源同样反射（沙箱 iframe / data: / file: 可利用），且 401 响应也照反射
$ curl ... -H 'Origin: null' http://152.53.165.53:8000/admin-api/settings
HTTP/1.1 401 Unauthorized
Access-Control-Allow-Origin: null
Access-Control-Allow-Credentials: true
{"detail":"Unauthorized"}
=> 浏览器不因 401 放弃读取，且 ACAC:true 允许带凭据。

4) 对照：无 Origin 时回落 Access-Control-Allow-Origin: *（双分支行为，不是固定白名单）
$ curl ... -D - http://152.53.165.53:8000/admin-api/info → Access-Control-Allow-Origin: *

5) 敏感端点鉴权前置真实存在
GET /admin-api/settings → 401 {"detail":"Unauthorized"}
POST /admin-api/tokens/page 空 body → 401；GET /admin-api/logs?token=FAKE_TOKEN_ABC → 401；
GET /admin-api/dashboard /logs /storage /test /notif /test/get_geminicli_auth → 同 401
GET /tokens/page /plugins /tasks /sora_invite_code → 618B SPA 回落（区分真 API 面/回落）
GET /tokens-plugin.zip → 200 4832B zip（Chrome MV3 扩展，抓 .google.com 全域 cookie）

# 判定为真实 API 前缀而非泛回落的方法（三连）
1) /admin-api/info 返回 200 + JSON（版本号字段），内容随路径不同；
2) /admin-api/settings、/tokens/page、/logs 返回 401 {"detail":"Unauthorized"}，与 SPA 的 200/首页 HTML 明显不同；
3) /admin-api/login 返回 400 中文业务错误（"账号或密码不正确"），不是 404/502。
=> 三层语义（200 数据 / 401 鉴权 / 400 业务）都能区分，说明是活的 GoFrame API，而非反代兜底。

# 证伪条件
若带 Origin 时 ACAO 恒为 * 或返回固定白名单域名，则"任意 Origin 反射"不成立
——实测 3 个不同 Origin（含 null）全部被原样回显，条件已满足。

---

# 实例扩展：185.150.189.65 的 5000 / 8000 两代际实例
（2026-11-10 11:43-11:46Z，finding 1363 / task#162，本机 curl -k --noproxy '*' 直连，单线程、间隔 1s、只读 GET、零凭据）

同一产品 pp 在本主机上有两套**不同代际、不同部署**的实例，均无凭据可读 /admin-api/info。

## 5000：pp 2.11.2（GoFrame 直出）
$ curl -sS -k -m 10 --noproxy '*' -D - http://185.150.189.65:5000/admin-api/info
HTTP/1.1 200 OK
Server: GoFrame HTTP Server
Content-Type: application/json
Access-Control-Allow-Origin: *
Access-Control-Allow-Credentials: true
{"demo":false,"name":"pp","version":"2.11.2"}          # body 45B

## 8000：pp 4.11.20（带 device_id 注册体系）
$ curl -sS -k -m 12 --noproxy '*' -D - http://185.150.189.65:8000/admin-api/info
HTTP/1.1 200 OK
Server: GoFrame HTTP Server
Content-Type: application/json
Access-Control-Allow-Origin: *
Access-Control-Allow-Credentials: true
{"device_id":"61be9e01-0d98-4bbf-967f-37ef85114a1a","start_at":"2026-10-08 12:12:26","version":"4.11.20"}   # body 105B
→ device_id：实例唯一 ID，可跨端口/跨时间聚合同一实例；
→ start_at：进程启动时刻 → 连续运行天数（本例 33 天）与补丁窗口推算。

## 形态三分（本主机 5000 实测，用于排除「全路径反代兜底」假阳性）
- 200 + 45B JSON（含 version 字段）           → /admin-api/info，真数据
- 401 + 25B {"detail":"Unauthorized"}        → /admin-api/settings、/logs、/storage/test、
                                                /notif/test、/dashboard、/sora_invite_code（6/6 恒 401，鉴权前置在位）
- 200 + 703B HTML（SPA 首页，<!doctype html>）→ /admin-api/zzz_noprof_60311、/login、/tokens/page、
                                                /plugins、/token/（未注册路径回落）
⇒ body 长度是**实例相关**的（另一实例是 71B/25B/618B），判定只认语义，不要硬编码字节数。

## 本主机的 CORS 形态：非法组合，非反射
5000 与 8000 的全部响应（含 401）均下发：
  Access-Control-Allow-Origin: *
  Access-Control-Allow-Credentials: true
  Access-Control-Allow-Methods: GET,PUT,POST,DELETE,PATCH,HEAD,CONNECT,OPTIONS,TRACE
  Access-Control-Max-Age: 3628800
区别说明：本主机**只观测到无 Origin 时的 ACAO:***，未做带 Origin 的反射测试；
ACAO:* 与 ACAC:true 同时下发是浏览器规范禁止的组合（带凭据时浏览器会拒绝读取），
危害低于「任意 Origin 反射」（后者已在 152.53.165.53:8000 独立实测）。
预检 Allow-Methods 含 CONNECT/TRACE、Max-Age 42 天仍属过宽配置。

## 本实例的定级依据
两代际实例公网零凭据泄露版本号、实例唯一 ID、服务启动时间，可供精确版本→已知漏洞匹配
与实例指纹聚合；但管理端点鉴权在位（6/6 恒 401），未取得任何身份，故定 medium 而非 high。

---

# 实例扩展二：185.150.189.65:8000（pp 4.11.20）预登录白名单结构
（2026-11-11 12:09Z，finding_id=1950 / task#162，本机 Linux curl --noproxy '*' 直连，串行 ≥3s，零凭据只读；
原始响应落盘 /root/artex/data/tasks/162/i80746/{info.body,info.hdr,logout.body,logout.hdr,b_settings.body,b_rand.body}）

## 白名单 = 三条（实测）
  POST /admin-api/login     → 设计内登录面（错误凭据返回 400 中文业务文案）
  GET  /admin-api/logout    → 302 /login，下发过期清除型 Cookie，无副作用
  GET  /admin-api/info      → 200 业务 JSON（device_id / start_at / version）
其余 /admin-api/** → JWTAuth 401。

## 原始报文
### ① /admin-api/info 匿名业务 JSON
$ curl -sS --noproxy '*' -A "$ARTEX_UA" -o info.body -D info.hdr \
       -w '%{http_code} %{size_download}\n' http://185.150.189.65:8000/admin-api/info
→ 200 105
  Content-Type: application/json
  Server: GoFrame HTTP Server
  Trace-Id: 5068c60560fce6181300803eabe0e569
body 逐字节：
{"device_id":"61be9e01-0d98-4bbf-967f-37ef85114a1a","start_at":"2026-10-08 12:12:26","version":"4.11.20"}

### ② /admin-api/logout 匿名 302（白名单第二项）
$ curl ... -o logout.body -D logout.hdr http://185.150.189.65:8000/admin-api/logout
→ HTTP/1.1 302 Found   5B body "Found"
   Location: /login
   Set-Cookie: tokens-jwt=; Path=/; Expires=Tue, 10 Nov 2026 12:09:35 GMT   ← 过期清除型，无副作用
   Trace-Id: f7f677595cfce6181100803eb52131df

### ③ 同刻四态对照（既非全站放行，也非 SPA 兜底）
$ curl ... http://185.150.189.65:8000/admin-api/settings
→ 401 25 md5=70d3405642ee5fc6f07bc639396f23ce  {"detail":"Unauthorized"}   ← JWTAuth 在位基线
$ curl ... http://185.150.189.65:8000/admin-api/zz_rand80746
→ 404 13297 md5=785496ed4ba0881bc3a85c94fbe30ca6  <!DOCTYPE html>…（Next.js SPA 兜底）← 未注册基线
补充：GET /admin-api/token/1/refresh、GET /admin-api/ra、GET /admin-api/set_geminicli_project_id、
POST /admin-api/testing 全部 401/25B 同 md5；
GET /admin-api/、GET /admin-api/generate_license 全部 404/13297B SPA。

### ④ 证伪条件
若 /admin-api/info 返回 401/25B（鉴权在位）或 404/13297B（未注册），
或 /admin-api/logout 返回 401/404 而非 302→/login，则「pre-auth 白名单含 info/logout」不成立。
实测 200/105B 业务 JSON 与 302/Location:/login，两条证伪条件均未出现。

## 为什么 low
- 三条 pre-auth 端点均为该产品设计语义（登录/登出/实例信息），非中间件漏挂；
  本轮另已确认 /token/ 与 /tokens/pool 等内部前缀才是真正的漏挂面（finding 75386，medium）。
- info 泄露字段经逐字段核查仅 device_id / start_at / version 三键，无 token、密钥、DSN、用户名、口令。
- logout 仅清除调用者自身 Cookie，对匿名者无状态变化。
- 无写面、未取得身份、无资金影响。
- 价值：device_id 跨会话设备指纹锚点；start_at 暴露精确重启时间窗（2026-10-08 12:12:26 起 34 天未重启，
  升级/重启窗口可预测）；version=4.11.20 精确版本指纹。

## 构建一致性附注
线上 /debug 自报可执行文件 sha256=c0e1b71d…（finding 80345），与本地归档件 4.11.20（c0b99081…）不一致；
但本构建 logout 返回 302→/login 而非 401/404，证明 pre-auth 白名单结构与归档件一致，该结论可跨构建沿用。

## 流量快照说明
本机 curl --noproxy '*' 直连，未经平台 mitmproxy 采集管道，故无流量快照；原始响应体/头全部落盘可重放。