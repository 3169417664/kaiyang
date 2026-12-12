# FastAdmin 前台改密接口 POST /changepwd.html 缺 __token__ 校验（CSRF 型强制改密）

实例：`http://www.zheyke.com/changepwd.html`
来源：task#244 / finding_id=3579（verified / confirmed / low）

## 1. 形态

FastAdmin（ThinkPHP5）前台会员中心两套会话/表单机制并存：

| 层 | 机制 | 服务端是否校验 |
|---|---|---|
| 身份 | 请求头 `token: <uuid>`（来自 `POST /api/user/login` 的 `data.userinfo.token`，**不是** `data.token`） | 校验（无 token → 401/跳登录） |
| 表单 | `GET /changepwd.html` 渲染 `<input type="hidden" name="__token__" value="0a2341227d0a1bdf0f103a88c7bc85ac" />` | **完全不校验** |

即：前端把 ThinkPHP 的 CSRF 令牌老老实实渲染出来了，后端 POST handler 里根本没有「缺 `__token__` 就拒绝」的分支。
只带 `token` 头 + 旧/新/确认三个口令字段，改密业务就被完整执行。

## 2. 前置条件

1. 一个可登录的前台账号（本例任务内自建，`uid=458`）；
2. 从 `POST /api/user/login` 取到会话 token，位置是 `data.userinfo.token`（UUID 形态）；
3. 通道：本例目标对默认出口间歇 TLS 阻断（直连恒 000），全部请求经第三方 HTTP 代理网关池发出（python `requests(trust_env=False)` + 网关 `proxies`；curl 走网关时注意别让网关按 URL 里的域名重写 Host，必要时 `--proxytunnel`），每发前先 `GET /index.php` 得 `200|62418B` 做网关探活。

## 3. 复现步骤

### ① 登录取裸 token

```http
POST http://www.zheyke.com/api/user/login
Content-Type: application/x-www-form-urlencoded

account=<acc>&password=<REDACTED>
```

```json
HTTP 200 | 723B
{"code":1,"msg":"登录成功","data":{"userinfo":{"id":458,"username":"<user>","token":"<uuid>"},...}}
```

### ② 证明前端有令牌、后端不看（关键对照）

```bash
curl -sS -A "$UA" "$H/changepwd.html" | grep -oE 'name="__token__" value="[0-9a-f]+"'
# → name="__token__" value="0a2341227d0a1bdf0f103a88c7bc85ac"   页面确实渲染了
```

### ③ 不带 __token__ 的改密（本条核心请求）

```http
POST http://www.zheyke.com/changepwd.html
token: <uuid>
X-Requested-With: XMLHttpRequest
Content-Type: application/x-www-form-urlencoded

oldpassword=<REDACTED>&newpassword=<REDACTED>&renewpassword=<REDACTED>
```

```json
HTTP 200 | 77B
{"code":1,"msg":"修改密码成功","data":"","url":"/login.html","wait":3}
```

> 实操建议：**新旧密码填同一个值**（本例就是把密码改成原值），验证完账号还能继续用，不污染。

### ④ 带 __token__ 的同请求（说明该字段对结果无影响）

带 `__token__=0a2341227d0a1bdf0f103a88c7bc85ac` + 同一 body → `302 → Location: /login.html`（FastAdmin 成功后的 redirect 形态）。
两种形态都成功 ⇒ 服务端没有「缺令牌就拒绝」的分支。

### ⑤ 负向对照（必做，否则容易把「恒返回成功」误判成本漏洞）

| 变体 | 响应 |
|---|---|
| `oldpassword=TotallyWrong999` | `200 | 104B` `{"code":0,"msg":"密码不正确","data":{"token":"..."},"wait":3}` |
| 不传 `oldpassword` | `200 | 110B` `{"code":0,"msg":"旧密码不能为空"}` |
| 叠 `id=999999` / `user_id=1` / `uid=1` | 仍恒为「密码不正确」，无指向他人账号的分叉 |

三条不同响应形态排除「接口恒返回成功」的伪结论，说明 `code:1` 是真实业务成功。

### ⑥ 后果确认：改密后旧会话立刻失效

改密成功后，原 token 再访问 `/api/user/index.html` → `401`；重新 `login` 仍 `200|723B`（账号可用）。

## 4. 判据（照抄）

1. `/changepwd.html` 页面里存在 `name="__token__"` → 前端该有的都有；
2. 不带任何 `__token__` 参数、只带有效 `token` 头提交改密 → `200 {"code":1,"msg":"修改密码成功"}`；
3. 错误旧密码 → `code:0 "密码不正确"`，缺旧密码 → `code:0 "旧密码不能为空"`（证明是真业务，不是固定文案）；
4. 改密后原 token 401、新口令可登录（证明口令真的被改写，而不是只回了个文案）。

四条同时成立才算本漏洞；第 2 条单条成立只能说明「参数可选」，不能定性。

## 5. 影响（不夸大）

- **只上报「缺失 CSRF token 校验」这一层**：服务端不校验 FastAdmin 标准表单令牌 `__token__`，第三方可在受害者已持有会话的前提下构造改密请求并静默提交。
- **旧密码仍是强制项**：错误/缺失都被拒，所以**不能**仅凭 CSRF 改掉不知旧密码的受害者账号 —— 验证者必须同时掌握旧密码才可能借 CSRF 完成改密，价值有限，故定 **low**。
- 改密成功后 token 立即失效 ⇒ 可当「强制踢下线」的轻量 DoS 面。
- **浏览器侧可利用性待补**：本例会话载体是请求头 `token:`（前端从 localStorage 取），纯跨站表单提交不会自动带上自定义头；只有该站同时接受 cookie 形态会话时才是经典浏览器 CSRF。本条证据只覆盖 header 形态，"cookie 会话是否等效"未单独验证。

## 6. 未发现（已证否，别再走）

- **读侧 IDOR**：`?id=` / `?uid=` / `?user_id=` 对响应逐字节无分叉，恒返回本账号数据；
- **改密跨账号**：加 `id` / `user_id` / `uid` 参数对结果无影响；
- **改密绕过旧密码**：旧密码错误或缺失均被拒。

## 7. 证伪条件（命中任一条就推翻本结论）

1. 不带 `__token__` 的请求返回 403 / 「令牌校验失败」而非 `code:1` → 缺失 CSRF 校验不成立（说明已修复）；
2. `code:1` 是固定文案 → 则错误旧密码也应返回 `code:1`（实际为 `code:0 "密码不正确"`，未触发）；
3. 改密后原 token 仍能访问业务接口 → 说明口令未被真实改写（应重新核对账号/字段名）。

## 8. 失败时的常见原因

| 现象 | 原因 |
|---|---|
| `401` / 302 到 login | `token` 头没带、带错成 `data.token`，或 token 已被上一次改密吊销 |
| `{"code":0,"msg":"密码不正确"}` | `oldpassword` 不对；先确认账号口令（若之前跑过会吊销会话的用例，重新登录） |
| 请求直接 `000` / TLS EOF | 出口被目标阻断；换出口节点/走代理网关（本例必须经网关），并每发前 `/index.php` 探活 |
| 200 但 body 是 HTML 登录页 | 被 WAF/重定向劫持，或被判定为未登录；检查 `X-Requested-With: XMLHttpRequest` 与 Content-Type |
| 改密成功但登录不上 | 确认 `newpassword`/`renewpassword` 两次一致，且长度/字符集满足前端与后端规则 |