# PostgREST count=planned 侧信道：能做什么、不能做什么

## 一、判据（先跑这三步再谈影响）
```bash
B=https://<ref>.supabase.co; A=<anon JWT>; T=<access_token>
# 1) 同一身份 planned vs exact
curl -s -D- -o /dev/null -H "apikey: $A" -H "Authorization: Bearer $T" -H 'Prefer: count=planned' \
  "$B/rest/v1/<table>?select=id&limit=0" | grep -i content-range   # 期望 206 */N
curl -s -D- -o /dev/null -H "apikey: $A" -H "Authorization: Bearer $T" -H 'Prefer: count=exact' \
  "$B/rest/v1/<table>?select=id&limit=0" | grep -i content-range   # 期望 200 */0
# 2) anon 面（判门槛）
curl -s -D- -o /dev/null -H "apikey: $A" -H 'Prefer: count=planned' \
  "$B/rest/v1/<table>?select=id&limit=0" | grep -i content-range   # 无 GRANT 的表恒 200 */0
# 3) 无 GRANT 对照（排除"通配 200"误判）
curl -s -H "apikey: $A" "$B/rest/v1/<存在但无GRANT的表>?select=*&limit=0"   # 401 42501 + hint 给出 GRANT 语句
```

## 二、能力边界（实测）
| 维度 | 结论 |
|---|---|
| 门槛 | **已登录账号**（表级 SELECT 已 GRANT）；anon 对无 GRANT 表恒 `*/0`，非匿名漏洞 |
| 数值性质 | `pg_class.reltuples` / `pg_statistic` 估算，**非精确行数**：gift_cards 383 vs 1148、trades 36 vs 21、trade_messages 64 vs 106、notifications 59 vs 88（双向偏差） |
| 唯一可用的谓词 | 列级 `IS NULL` / `IS NOT NULL`（null_frac）：submissions.digital_code 48/20、notes 46/22，恰好闭合总数 |
| 不可用的谓词 | `eq`（任意串与真值同 `*/1`）、`like`（同 `*/1`）、`created_at=gt./lt.`（区间不生效，恒同值）→ **不能做值 oracle、不能逐字符还原卡码** |
| 行内容 | `select=*` 与资源嵌入（父子双向）均 `200 [] */*`；`Accept: text/csv` 只回空行；HEAD 无响应 |
| 写侧 | `POST` 直接 403 `42501 new row violates row-level security policy`（全部表） |
| 跨 schema | `Accept-Profile: storage/auth/pg_catalog` 一律 406 `PGRST106 Only the following schemas are exposed: public, graphql_public` |

## 三、可复用的副产品：用 planned 做表清单探测
对候选表名逐个发 `?select=id&limit=0` + `Prefer: count=planned`：
- `206 */N`（N>0）→ 表存在且有表级 SELECT，且 N 给规模（估算）
- `200 */0` → 存在但当前角色看不到任何行（或统计未生成）
- `401 42501` → 存在但无 GRANT（hint 会给 GRANT 语句）
- `404 PGRST205` → 不存在（hint 推荐最相近真实表）

91 个候选名在 cardcashgo 上命中 29 张非零表：ledger_entries(151)/disputes(232)/gift_card_verification_files(190)/submissions(68)/submission_files(29)/support_tickets(88)/support_ticket_notes(345)/support_chat_messages(70)/messages(466)/message_attachments(245)/notifications(59)/notification_events(51)/user_blocks(236)/staff_permissions(10)/trade_evidence(127)/referral_earnings(205)/referral_code_audit(127)/ambassador_payout_requests(123) 等。

## 四、结论口径
定级 **low / info-expose**：纯数量级泄露，无行内容、无 id、无时间、无卡号。**不要**把它当作兑换凭证读取路径（历史 finding#864 已证伪逐字符还原：planned 对唯一值零判别力）。复核时务必同时报 planned 与 exact 两个值、以及一个可读表（如 gift_cards）的 planned/exact 差，证明 planned 只是估算。