## 判据
前端 bundle 里 Drizzle insert schema 的 `omit({...})` 就是服务端批量赋值可写字段的精确清单：被 omit 的字段（主键/status 类/时间戳）提交必被忽略，其余字段（含 paymentAmount/adminNotes/adminHidden 这类"管理侧"字段）全部透传落库。POST /api/transactions 200 回显即确认。

## 利用（本靶实测，2026-11-05）
POST /api/transactions（普通用户会话）body 加 `"paymentAmount":"9999.00","adminNotes":"APPROVED BY ADMIN - payout authorized $9999.00","adminHidden":true` → 200 落库，GET /api/transactions 回读一致。消费链从 bundle 静态定位：用户仪表盘把 paymentAmount 渲染成 "+$" 收益、adminNotes 渲染成管理员备注；管理端编辑表单预填 DB 值并 PATCH /api/admin/transactions/{id}（污染值直通管理员结算工作流）；POST /api/admin/clear-data 文案 "hiddenCount transactions removed from view" 证明管理端列表按 admin_hidden 服务端过滤。

## 升级面阴性清单（别再试）
- status/paymentStatus/validationStatus 提交被忽略（omit）→ 无法自我审批；
- PATCH {id}/cancel 强制 status=paymentStatus="cancelled"，body 其它字段全部忽略；
- PATCH/PUT /api/transactions/{id} 无路由（301 SPA 兜底）；
- body 提交 userId/id 被服务端覆盖（会话用户 + 新 UUIDv4）→ 行归属种植不可行；
- GET /api/stats 的 totalEarned 不聚合 pending 行的 paymentAmount → 用户侧统计不受骗。

## 上限
该类漏洞只写自己单行、无跨用户读、无行数信号：**不构成拖库通道**；资金影响兑现依赖 admin 会话。对同类目标按"可污染字段 → bundle 找消费方 → 判断是否直通管理端工作流"三步定上限，消费方只在前端展示层时降级为展示欺骗。