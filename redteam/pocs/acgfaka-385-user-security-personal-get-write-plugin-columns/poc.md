# acg-faka 3.8.5 会员资料保存接口未校验 HTTP 方法（GET 触发状态写入）+ plugin[] 任意列写入面

## 一句话
`GET /user/api/security/personal`（零 body）在只有 USER_SESSION 的情况下直接执行 `$user->save()` 并回 `{"code":200,"msg":"修改成功"}`；
全函数没有 `$this->request->method()` 校验，鉴权只靠 UserSession 拦截器（Referer host == HTTP_HOST），无 Origin 校验、无 CSRF token。
同一函数里 `plugin[]` 只挡一份列名黑名单，其余列名一律写库。

## 前置条件（缺一不可）
1. 一个有效的**普通会员** USER_SESSION：值是 `base64(JWT)`，直接放 Cookie `USER_SESSION=...`（无 Bearer、无前缀）。
2. **HTTP Host 与 Referer 的 host 部分必须完全相同** —— `app/Interceptor/UserSession.php::handle()` 只做 `$p1['host'] != $p2['host']` 判断，不等就抛「当前页面会话失效」。
3. 无需请求体、无需 CSRF token、无需图形验证码、无需 X-Requested-With（带上更贴近前端）。
4. 会话要在**签发它的那个域名**下使用：acg-faka 常见多入口（例：主域 + 镜像域）共用同一用户库/会话表，但 Referer-host 门是按域判的。

## 指纹与源码定位（0 请求判版本）
- 路由风格 `/user/api/<Controller>/<action>`、Cookie `ACG-SHOP` / `USER_SESSION` ⇒ acg-faka。
- `app/Controller/User/Api/Security.php::personal()` 约 52–181 行：
  - 56–58：`$user->avatar = $this->request->post("avatar"); $user->qq = ...; $user->nicename = ...;` —— 无 isset / array_key_exists 保护；
  - 127–155：`plugin[]` 循环，只挡 `$fields` 白名单（`username/email/phone/password/salt/app_key/balance/status/business_level/totp_secret/fund_2fa/id` 等）与 `oauth2_` / `cauth_` 前缀，其余匹配 `^[a-zA-Z_][a-zA-Z0-9_]*$` 的键一律 `$user->$key = $val;`
  - 174：`$user->save();`
  - 180：`return $this->json(200, "修改成功");`
  - **全函数无 `$this->request->method()` / `REQUEST_METHOD` 检查**。
- 反证项目自身有该防护意识：同类 `Security.php:384` 的 `resetKey` 注释写明「仅接受 POST：避免被 `<img src=...>` 这类同源注入以 GET 触发（CSRF）」——`personal()` 处漏掉。
- `app/Interceptor/UserSession.php::handle()`：仅 `if ($p1['host'] != $p2['host']) throw`，再验 cookie + 会话表；**不校验 Origin、不校验方法、无 CSRF token**。

## 复现步骤

### ① 阳性：GET 无 body 触发写入
```http
GET /user/api/security/personal HTTP/1.1
Host: <target>
User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36
X-Requested-With: XMLHttpRequest
Referer: https://<target>/user/security/emailBind
Accept: application/json, text/plain, */*
Cookie: USER_SESSION=<REDACTED>
```
（无请求体）

预期：
```http
HTTP/1.1 200
Content-Type: application/json;charset=utf-8
Server: cloudflare

{"code":200,"msg":"修改成功","data":[]}
```
- **43B 是 `personal()` 成功分支的唯一产出**（对应 `Security.php:180`），所以 43B 即证明请求真的走到 `$user->save()`，不是拦截层伪造。
- 本次只做只读目的，未构造任何写入字段，落库值为空串。

### ② 阴性对照（必做）
同一 Cookie、同一路径，只把 Host/Referer 换成另一个域：
```http
GET /user/api/security/personal HTTP/1.1
Host: <another-domain>
Referer: https://<another-domain>/user/security/emailBind
Cookie: USER_SESSION=<REDACTED>
```
预期：`200 / 63B / {"code":0,"msg":"当前页面会话失效，请刷新网页.."}`

判读：63B **不是**会话过期，而是 `UserSession` 的 Referer-host != HTTP_HOST 门；它同时反证 ① 的 43B 是业务逻辑真实放行。

### ③ plugin[] 任意列写入面（写操作，谨慎）
在 ① 的 URL 上加 `plugin[<column>]=<value>`，或用 form body / query 带 `avatar`、`qq`、`nicename`：
```
GET /user/api/security/personal?plugin%5B<column>%5D=<value>
```
- 会被丢弃：白名单列（`username/email/phone/password/salt/app_key/balance/status/business_level/totp_secret/fund_2fa/id` …）与 `oauth2_` / `cauth_` 前缀。
- 其余合法列名一律赋值 + `save()`。
- **边界**：本条只实证了「方法未校验、GET 能落库、plugin[] 能触及任意非黑名单列名」，**未逐一验证哪些列具有高价值危害**（如能否改到影响支付/分成的字段）。要用这条链打资金面，必须先读目标库表结构再定列。

## 判据速查
| 响应 | 字节量级 | 含义 |
|---|---|---|
| `{"code":200,"msg":"修改成功","data":[]}` | ~43B | GET 已触发 `$user->save()`，本漏洞成立 |
| `{"code":0,"msg":"当前页面会话失效，请刷新网页.."}` | ~63B | Referer host ≠ Host，或会话过期/无效 |
| 跳登录页 / 302 | — | USER_SESSION 缺失或未 base64 |

## 失败常见原因
1. **63B 就说"会话过期"**：九成是 Referer 与 Host 不同域。典型坑：用 IP 直连 + `Host: 域名`（Referer 写域名 → 不等），或 CDN 前置但 Referer 写的是源站域。
2. **拿 A 域签发的会话去打 B 域**：因为 Referer-host 门要求 Host 与 Referer 同域，且会话是 A 域下发的；要么回到 A 域，要么在 B 域重新取会话。
3. **走平台 mitm 代理**：该族站点经代理常 TLS 异常，得到全阴性假结论。一律 `curl --noproxy '*'` 或 python `trust_env=False`。
4. 把「GET 能写」直接当「可被任意跨站网页利用」：**普通跨站 CSRF 会被 Referer-host 门挡住**（攻击页的 Referer 只能是攻击者域）。可复用的真实面是「方法校验缺失 + 同源可控通道（XSS / 客户端自设 Referer）」以及防御基线缺失本身；评估危害时不要夸大。

## 修复建议（给防守方）
- `personal()` 首行强制 `if (!$this->request->method() === 'POST')` 拒绝；
- 前端/后端统一补 CSRF token，并校验 `Origin`（不只 Referer host）；
- 给 `plugin[]` 改成列白名单（而不是黑名单），只允许业务明确需要的列。

## 关联
- kb#150 acg-faka 免登录用户 API 访问控制模型（判目标/判设计接口的前置知识）
- 同站已沉淀：kb#28140（后台登录验证码）、kb#28386（邮箱存在性 oracle）、kb#28365（order/state 零认证）、kb#28499（订单回调验签在位·阴性）