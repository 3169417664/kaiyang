# BetterWin PUT /api/v1/user/update-profile：email 未被白名单剔除

## 判定法（写-回读一致性）
1. `GET /api/v1/user/user-detail` 记基线 `{id,email,emailVerified}`。
2. `PUT /api/v1/user/update-profile` 只改 `email`（单变量）。
3. 再次 `GET user-detail` 回读：`email` 变成探针值 ⇒ 缺口成立；不变 ⇒ 服务端丢弃，判否。
4. 边界对照：同体追加 `vipLevel/kycStatus/balance/role` → 回读全不变，证明是**部分**白名单而非全放行。

## 影响
- 可把账户联系邮箱改为攻击者可控地址，配合"邮箱验证/找回"链路构成接管前置（是否可完成接管取决于验证策略，本条未闭环，勿升级叙述）。
- 无 admin 字段提权；不涉及资金字段。

## 同类同站条目
- kb#28804：signup 采信客户端 `affiliateId`（归因污染）。
- kb#28823：signup 零邮箱验证即签发完整 accessToken。
- kb#28885：signup IP 风控信任 XFF/CF-Connecting-IP。