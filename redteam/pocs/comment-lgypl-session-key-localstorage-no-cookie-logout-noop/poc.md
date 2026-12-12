# 评论后端会话设计缺陷：key 只在 body/localStorage（无 Cookie、无 HttpOnly），logout 不销毁

## 概述

站群落地页内嵌的评论模块（`lgyPl_v2`）后端在 `https://com1.<hash>.com/com/`（`com2.` 同名同后端）。其会话机制有两处硬缺陷：

1. **服务端完全不用 Cookie**。登录响应不带任何 `Set-Cookie`，key 只在 JSON body 里返回，由前端脚本写入 `window.localStorage.login_key`。登录态只由请求参数 `ck` 判定（`state.html`），登出只由 `k` 判定（`logout.html`）。
2. **`logout.html` 是空操作**。它返回 `{"msg":1,"code":0}` 声称成功，但服务端不销毁、不标记失效任何东西；同一个 key 在登出后继续完整可用。

叠加同组件 `token` 永不轮换（见姊妹条目 `comment-lgypl-login-key-ts-unchecked-static-token`），得到一枚**不可撤销、可离线伪造、可长期复用**的会话。

## 影响

- key 存 localStorage ⇒ **无 HttpOnly / Secure / SameSite**。任一同源 XSS、共享终端、本机读取、抓包、Referer/日志泄露，都能一次性拿走，之后长期有效。
- 用户点了"退出登录"也无效，误以为已下线；服务端无任何吊销路径可观测。
- `role=1`（站管）的 key 泄露即等权限维持：可直接调 `/com/delete.html` 删除任意站点评论，无需重登/二次验证。
- 与 token 永不轮换叠加，等于"永久会话"；被盗后唯一的止损手段是服务端重置该账号 token。

## 严重等级

medium（单看无 Cookie/无 HttpOnly 是 low，叠加上"logout 不失效 + token 永不轮换 + role 全局"抬到 medium）。

## 受影响接口与参数

- `POST /com/login.html`（`account` / `pwd` / `site_id`）—— 返回 key，**无 Set-Cookie**
- `GET /com/state.html`（`ck` = key，`id` = site_id）—— 登录态/角色判定
- `GET /com/logout.html`（`k` = key）—— 宣称登出，实际无副作用
- `GET /com/delete.html` —— 按 `role` 鉴权，role=1 可删评论

## 前置

1. 目标页面内嵌该评论模块，能从落地页 HTML 里 grep 出后端基址（`https://com1.<hash>.com/com/`）。
2. 一个有效账号（弱口令爆破所得或自有账号）。
3. **必须 iPhone UA**（桌面 UA 全站 403，这是站点 WAF 的 UA 白名单，不是鉴权）：
   `Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1`
4. key 含 `+` / `/`，拼进查询串必须 URL 编码。

## 复现步骤

### 1. 证明登录不发 Cookie

```bash
UA='Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1'
curl -sS -k -m 25 -D - -o body.txt -A "$UA" -X POST "https://com1.<hash>.com/com/login.html" \
  --data-urlencode "account=<账号>" --data-urlencode "pwd=<口令>" --data "site_id=<site_id>"
```

响应头只有 `server` / `date` / `content-type: application/javascript` / `access-control-allow-origin: *`，**没有任何 `Set-Cookie`**：

```
jsonpReturn({"msg":"success","code":0,"data":{"key":"<key>"}});
```

即会话载体只能是 body/前端存储，天然没有 HttpOnly/Secure/SameSite 保护。

### 2. 证明服务端忽略 Cookie，只认 ck

```bash
curl -sS -k -m 20 -A "$UA" -H "Cookie: lh-auth=AAAA" -G \
  "https://com1.<hash>.com/com/state.html" \
  --data-urlencode "ck=<key>" --data "id=<site_id>"
```

垃圾 Cookie + 真 key → 依然

```
jsonpReturn({"msg":"success","code":0,"data":{"username":"<账号>","userpic":"https://...","role":0,"islogin":1}});
```

反向对照：只发 `Cookie: lh-auth=<key>`、不带 `ck` → `islogin:0`。证明 Cookie 只是摆设。

### 3. 证明 logout 不失效

```bash
curl -sS -k -m 20 -A "$UA" \
  "https://com1.<hash>.com/com/logout.html?callback=?&k=<key>"
# ?("msg":1,"code":0,"data":"")     ← 声称成功

# 立刻用同一个 key 复查
curl -sS -k -m 20 -A "$UA" -G "https://com1.<hash>.com/com/state.html" \
  --data-urlencode "ck=<key>" --data "id=<site_id>"
# {"username":"<账号>","role":0,"islogin":1}   ← 完好如初
```

## 判据

三连全过才算成立，缺一不算：

1. 登录响应头无 `Set-Cookie`，key 仅在 body；
2. `Cookie: lh-auth=<任意值>` 不影响结果、只认 `ck`；去掉 `ck` 立刻 `islogin:0`；
3. `logout.html` 返回成功，随后同 key 的 `state.html` 仍 `islogin:1` 且身份/角色不变。

## 失败常见原因

1. 用桌面 UA → 403。
2. key 未 URL 编码，`+` 被解成空格、`/` 截断。
3. 只发 Cookie 不发 `ck`，得到 `islogin:0`，误判"Cookie 可用/会话失效"。
4. `id=0` → `islogin:0`；`id` 必须非 0。
5. 纠结 com1./com2. 是两套系统 —— 同源同后端，行为一致，别重复试。
6. 把 login 响应里的 `jsonpReturn(...)` 包装当异常 —— 用 key 字段即可，与 JS 回调无关。