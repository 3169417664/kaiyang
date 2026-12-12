## 现象

对本任务靶标 `gmnlzlvbrzdymemmmjpy.supabase.co`（零账号零 Cookie，仅前端硬编码 anon JWT）逐表探测：

| 表 | 请求 | 状态 | Content-Range | body |
|---|---|---|---|---|
| cdk_cards（制卡核心业务表，必然有行） | `?select=id&limit=1` + `Prefer: count=estimated` | 200 | `*/0` | `[]` |
| card_transactions（流水表） | 同上 | 200 | `*/0` | `[]` |
| virtual_cards | 同上 | 200 | `*/0` | `[]` |
| **plans（配置表，RLS 豁免）** | 同上 | **206** | **`0-0/19`** | `[{"id":4}]` |

同一套 `count=estimated` 口径在 `plans` 上正确给出物理估计行数 19，在 `cdk_cards` 上却是 `*/0` —— 而 `cdk_cards` 是该站制卡/发券业务的核心表，业务上必然有行。

## 结论

PostgREST 的 `Content-Range` 与 count 都是**在 RLS 过滤之后**计算并回报的。当表的 RLS 策略把 anon 可见行集压成空集时：

- `count=exact` → `*/0`
- `count=planned` → `*/0`
- `count=estimated` → `*/0`（reltuples 也不回报，直接沿用过滤后结果）

三者同时退化成一个常量，**与表的物理内容完全无关**。

## 由此作废的一类推论

以下推论在本类目标上全部不成立，需要重估：

1. `*/0` ⇒ 表是空表
2. `*/0` ⇒ 没有行可以被 UPDATE/INSERT 命中（从而判定某写函数「空洞」）
3. 写操作前后 `*/0` 不变 ⇒ 写没有发生
4. 表侧行数/md5 前后不变 ⇒ 利用不成立

## 正确的替代判据

- **业务聚合接口的响应体逐字节 md5**：走应用层视图（如 `/api/users/orders`），绕过 PostgREST 的 RLS 直读面，才能观测到真实的行级变化
- **表级 GRANT 三态**（只判权限，不判内容）：
  - `200` → GRANT 开着，但行可能被 RLS 全遮（**读不到 ≠ 不存在**）
  - `401` + `42501 permission denied for table` → 表级 GRANT 已关，连行数都不可观测
  - `404` + `PGRST205` → 表不在 schema cache 中；**此时 hint 字段会反证真实表名**（如 `virtual_card_balances` 不存在 → hint 推荐 `public.virtual_cards`），是低成本表名枚举手段
- **若目标是判定某 RPC 函数体的 UPDATE 是否命中行**：必须先从能真正读到行的通道拿到真实主键（高权凭据 / service_role / 后台接口），再用 `Prefer: return=representation` 观察回吐；纯 anon 视角在 RLS 全遮时**结构性无法完成该判定**，属原理不通而非阴性。

## 对列集定位的附带价值

列 oracle（逐列单发 `?select=<col>&limit=1`，200=存在 / 400 `42703`=不存在）不受 RLS 影响，仍然是可靠手段。当 RPC 返回复合类型时，把该复合类型的字段集与候选表的真实列集做逐字段比对，可以**在两个方向上都做排他**（本例：`virtual_cards` = {id,card_name,balance,status,created_at} 与 RPC 返回类型逐字段一致；`cdk_cards` = {id,card_code,card_type,status,used_at,order_id,created_at} 恰好互补），从而把 `UPDATE` 目标表从「未知不可见表」收敛定位到具体表名。这一步在整个 RLS 全遮的环境里依然可行。