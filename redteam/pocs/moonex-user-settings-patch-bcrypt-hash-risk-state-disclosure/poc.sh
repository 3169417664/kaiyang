# PATCH settings 回吐口令摘要与风控状态

## 请求
```
PATCH /api/v1/user/settings HTTP/1.1
Host: api.moonex.in
Content-Type: application/json
Authorization: Bearer <普通用户 token>

{}
```

## 响应（节选）
```json
{
  "id": 12345,
  "email": "u***@example.com",
  "passwordHash": "$2b$12$................................................",
  "failedLoginAttempts": 0,
  "lockedUntil": null,
  "twoFactorEnabled": false,
  "kycLevel": 2
}
```

## 判据
- 空 body `{}` 的 PATCH（无任何字段变更）仍返回**完整序列化对象**，其中含
  `passwordHash`（bcrypt `$2b$12$`）与 `failedLoginAttempts`/`lockedUntil`；
- 换 `PUT`/`GET` 同端点对照，看是否只有 PATCH 走了一条未裁剪的序列化器 ——
  常见成因是 update 后 `return Response(serializer.data)` 用了 `fields = '__all__'`。

## 价值
- **bcrypt 摘要离线爆破**：`$2b$12$` 成本较高，但弱口令仍可破解；
  拿到明文后可横向撞库（用户常在交易所/邮箱复用口令）；
- `failedLoginAttempts`/`lockedUntil` 让攻击者能**精确控制**撞库节奏：
  在临近锁定阈值时停手，或判断当前账号是否已被人打过；
- 与 `/api/v1/user/detail/` 类接口的 PII 泄露组合时，可精准定位高价值账户。

## 失败常见原因
- 序列化器用了 `write_only=True`（正确做法）→ 不回吐，本条不成立；
- 需 CSRF（Django session 模式）→ 换成 Bearer 或带 `X-CSRFToken`；
- 401/403：token 过期或该端点要求二次认证（`X-2FA-Code`）。