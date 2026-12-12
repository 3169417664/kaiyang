## 结论（阴性，别重走）

money.com 的 Element 统一用户库里，**邮箱域不参与任何权限推导**：用自建 `@money.com` 地址（非员工、非真实邮箱）造出的账号与 `@example.com` 对照账号在注册、登录、会话、后台访问上完全同构。

## 实测矩阵

| 邮箱域 | 注册(sign-up, with_password=true) | 是否要求邮箱验证 | whoami 字段集 | /admin/ (--resolve 13.33.67.115) | mu-dd-ad/Admin Dashboard |
|---|---|---|---|---|---|
| @money.com | 200 text/javascript，trackSignupAndIdentify 回显 | 否（当场可 signin） | email/firstName/lastName/uid/jti | 200 / 132386B ×4 轮 | 无 |
| @example.com | 200 同上 | 否 | 同上 | 200 / 132386B ×2 轮 | 无 |
| 匿名(无 __mut) | — | — | — | 200 / 132386B | 无 |

- 注册响应无 captcha、无 authenticity_token、无 SSO 导流、无“员工账号请联系 IT”类提示；@money.com 未被拒。
- signin 返回 `{"status":"success","data":{email,firstName,lastName,uid,jti}}`，Set-Cookie `__mut`(HS256 JWT)、`__mub`、`encoded_id`；无需收件箱验证。
- /admin/ 为 200 软 404 壳（<title>Money</title>），7 次请求体积恒定 132386B，四组后端实例间无分叉。

## 可复用口径

测“邮箱域→权限位”假设：造 `zzprobe<rand>@<目标企业域>` 1 个 + `@example.com` 对照 1 个（with_password=true 单步），signin 取 __mut，whoami 比字段集，带 __mut 直连 CF 边缘 GET /admin/ 比体积/标记。判据：字段集与体积任一不一致才算分叉。

## 顺带遗留（非 pm 面）

挑战站仍完全不校验邮箱所有权，`@money.com` 地址可被任意匿名占用注册，构成冒用员工邮箱的社工前置风险（与 pm 无关）。