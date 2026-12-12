## 判据
对照三发（同一 Cookie、同一路径）：
1. 正常 Origin（如 https://target）→ 业务响应；
2. Origin: https://evil.example.com → 若返回 403/错误页，说明有 Origin 中间件；
3. 删除 Origin 头、方法/体不变 → 若返回业务响应（而非 403），即 fail-open。

注意：`Origin: null`、尾点、www、`:443`、后缀拼接、userinfo、fragment、重复头、非法端口等变体通常仍被 403，不要把它们与「缺失 Origin」混淆。真实浏览器场景里可产生「无 Origin」的跨站请求主要是 `<a ping>`、部分老式表单/导航触发的空体 POST；跨站 fetch/XHR 必带 Origin。

## 可利用性阶梯（逐层验证，缺一不可）
1. **状态是否真变**：选一个可观测写端点（logout 最稳），无 Origin 调用后回读 /me 或列表确认状态变化。只有回显 200 不算。
2. **body 能否被浏览器投递**：端点是否 `application/json`-only？
   - 用 `-H 'Content-Type: application/x-www-form-urlencoded' --data 'a=1&b=2'` 与 `text/plain` 直发 JSON 各测一次；
   - 若返回「字段缺失/来源不支持」类业务错误，说明体未被解析 → 浏览器表单无法利用；
   - 浏览器表单只能产生 urlencoded/multipart/text-plain；跨站 fetch/XHR 必带 Origin（会 403）。
   - text/plain 表单可构造「等号落在字符串内」的合法 JSON（name=`{"a":"` value=`"}` → `{"a":"="}`），但仅当服务端用 `express.json({type:'*/*'})` 之类放宽类型时才有意义。
3. **无 body 写端点清单**（从生产 bundle 找 `method:"POST"` 且无 body 的调用）：常见仅 logout、AI/session、notifications/{id}/read。逐个评估：是否高价值、id 是否可猜（ObjectId 不可猜）。
4. **鉴权是否被一并跳过**：用无 Origin + 无 Cookie 访问 admin/管理接口，若仍 401/403，则 fail-open 只影响 CSRF 层，不影响认证。
5. **GET 型向量**：很多 SPA 对未匹配 GET 回 200 HTML，必须回读状态验证是否真触发（GET /api/auth/logout 可能只是落入 SPA，无副作用）。

## 结论口径
- 仅 logout/通知已读可触发 → 低危（DoS/UI 骚扰），不产生会话、数据或权限收益。
- 若存在无 body 的高价值写端点（如 admin 降权、绑定邮箱）或服务端放宽了 JSON 类型 → 升级为实质 CSRF，再评估。
- CSRF 不产生可登记 WebShell/隧道，别按「拿到入口」记账。

## 实测样本（2026-11-05，单目标自控会员，单发间隔≥1.5s）
会话 Cookie 为 `SameSite=None; Secure; HttpOnly`，会员侧无 CSRF token（admin 侧另有 x-admin-csrf）。

### 1) 双对照 + 状态回读（核心三连）
```
POST /api/auth/logout HTTP/1.1
Host: <target>
Cookie: <session>
Origin: https://evil.example.com
Content-Length: 0
-->
HTTP/1.1 403 Forbidden
{"message":"Untrusted request origin."}
```
```
POST /api/auth/logout HTTP/1.1
Host: <target>
Cookie: <session>
Content-Length: 0
（不发 Origin、不发 Referer）
-->
HTTP/1.1 200 OK
{"ok":true}
```
```
GET /api/auth/me HTTP/1.1
Host: <target>
Cookie: <session>          <-- 同一 Cookie
-->
HTTP/1.1 401 Unauthorized
{"message":"Invalid session."}
（重新登录后 /me 恢复 200，证明是真实作废而非错误回显）
```

### 2) 另一条无 body 写端点直达业务层
```
POST /api/auth/dashboard/notifications/<bogus ObjectId>/read
（无 Origin、空体）
-->
HTTP/1.1 404 Not Found
{"message":"Notification not found."}
```

### 3) 资金端点为何不可被 CSRF 驱动（同字段复测）
```
POST /api/auth/wallet/withdraw/request
application/json + 无 Origin                -> 400 {"code":"WITHDRAWAL_REQUEST_KEY_REQUIRED"}   # JSON 被解析，进了业务层
application/json + Origin: evil.example.com -> 403 {"message":"Untrusted request origin."}
application/x-www-form-urlencoded + 无 Origin -> 400 {"code":"WITHDRAWAL_SOURCE_UNSUPPORTED"}     # 体未被 JSON 解析
text/plain（原始 JSON）+ 无 Origin            -> 400 {"code":"WITHDRAWAL_SOURCE_UNSUPPORTED"}
```
登录端点同理：text/plain 或 urlencoded 提交 → 500 {"message":"Login failed."}，体内未被解析，不存在表单型 login CSRF。

### 4) 已排除的伪向量
```
GET  /api/auth/logout（无 Origin，<img> 式）        -> 200 但返回 SPA HTML；随后 /me 仍 200（GET 不触发登出）
GET  /api/auth/admin/session（无 Origin、无 Cookie）-> 401（fail-open 不跳过鉴权）
Origin: null / 尾点 / www / :443 / userinfo / 重复头  -> 仍 403
```

### 5) 典型失败原因排查
- 只看到 200 就下结论 → 必须回读状态，很多 SPA 对任意 GET 回 200 HTML。
- 把 `Origin: null` 当缺失 Origin → 服务端通常按字符串白名单处理，仍拒。
- 用 curl 复现成功就认为浏览器可利用 → 浏览器跨站 fetch 必带 Origin；只有无 Origin 的空体请求才现实，且必须落在无 body 写端点上。
- 忽略 Cookie 的 SameSite：`SameSite=Lax` 时跨站 POST 不携带 Cookie，即使 fail-open 也无法驱动；`None` 才是前提。

## 修复
Origin 校验 fail-closed（缺失时拒绝非 GET/HEAD），或引入双提交 Cookie / X-CSRF-Token；Cookie 评估改为 SameSite=Lax；无 body 写端点（logout、notifications read）加 token 与资源归属校验。
