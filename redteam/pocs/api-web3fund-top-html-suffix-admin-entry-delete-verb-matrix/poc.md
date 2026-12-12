# admin 条目级 DELETE 在 *.html 白名单穿透下的完整动词矩阵（api.web3fund.top）

补齐历史空缺：finding 44135 的 reproduction 曾写「DELETE 等其他动词按约束未执行」，44335 只做了 OPTIONS/PUT。本条目把四族条目路由的未认证 DELETE 全部打完，并给无后缀阴性基线。

## 实测矩阵（2026-11-12 15:25–15:27 UTC+8，task#198 intent#44966，9 发单发不重试，无 Cookie/Token，空 body，间隔 13s，curl --noproxy '*' --path-as-is）

| 请求 | 状态 | 长度 | 说明 |
|---|---|---|---|
| DELETE /api/admin/system-config/999999999.html | 500 | 139B | BasicError 500，path 原样回显 → 已进方法体后异常 |
| DELETE /api/admin/system-config/999999999 | 401 | 0B | 阴性基线：无 .html 被 Security 拦 |
| DELETE /api/admin/announcements/999999999.html | 400 | 129B | BasicError 400 → Long 主键转换失败，方法体未进 |
| DELETE /api/admin/announcements/999999999 | 401 | 0B | 阴性基线 |
| DELETE /api/admin/banners/999999999.html | 400 | 123B | 同上，Long 转换失败 |
| DELETE /api/admin/banners/999999999 | 401 | 0B | 阴性基线 |
| DELETE /api/admin/systemconfigs/999999999.html | 500 | 139B | 已进方法体后异常（String key） |
| DELETE /api/admin/systemconfigs/999999999 | 401 | 0B | 阴性基线 |
| POST /api/admin/process-block.html {"blockNumber":1} | 404 | 117B | 白名单放行但无 POST 映射（该 URL 历史仅 GET） |

## 与之互证的动词映射（同任务 worker#149 / intent 44346，GET 探针）

- GET /api/admin/system-config/1.html → **405 + `allow: DELETE`**
- GET /api/admin/systemconfigs/1.html → **405 + `allow: DELETE, PUT`**
- GET /api/admin/announcements/1.html → **405 + `allow: PUT, DELETE`**
- GET /api/admin/banners/1.html → **405 + `allow: PUT, DELETE`**

## 判读

- 四条 URL 的动词映射确实存在且都含 DELETE；本轮 DELETE 打的是真实映射，不是空路由。
- 无任何 2xx/204 → 未认证删除**没有真实执行**，无副作用，不构成可上报 finding（critical 不成立）。
- 分型清楚：
  - `system-config` / `systemconfigs` 的 @PathVariable 不是 Long（否则应 400），走 String，9 位 id 查无记录后抛异常 → 500。**鉴权已穿透 + 动词已可达**，只差一个不抛异常的入参（真实存在的 key 或 admin JWT）。
  - `announcements` / `banners` 的 @PathVariable 是 Long，`"999999999.html"` 绑定阶段就失败 → 400，9 位 id 与历史 id=1 行为一致，说明是**后缀污染**而非 id 取值。
- 500 体无 message 字段（server.error.include-message=never），捞不到异常类名/schema，别再从 500 里找栈。

## 不要做什么

- 不要再对 announcements / banners 发任何 `.html` 的 PUT/DELETE——Long 转换硬失败，已两次证否。
- 不要再指望 500 回显；system-config/systemconfigs 的差距只能在「合法入参 / 已认证」上补，不是换 id。
- 手里没有真实 id 时严禁对这几族发 DELETE（本轮用 999999999 只是为了不碰撞真实行；真 id 删除会污染业务数据）。