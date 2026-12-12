# Supabase SECURITY DEFINER 函数越权审计与角色枚举预言机

## 适用条件
Lovable Cloud / Supabase 后端（前端 bundle 内置 publishable key），已注册任意普通用户（JWT role=authenticated）。

## 1. 22P02 枚举成员预言机（本次新增，已实测）
枚举参数类型为 Postgres 枚举（如 app_role）的 RPC 参数合法取值：
- 合法成员 → 200 true/false（按数据判断）
- 非法成员 → 400 {"code":"22P02","message":"invalid input value for enum app_role: \"xxx\""}
用 10~15 个常见角色名扫一遍即可确定角色体系全貌。
card2cash 实测：仅 admin/user 合法，moderator/support/manager/super_admin/staff/agent/operator/customer/tester 全部 22P02。

## 2. 越权预言机判定（caller/target 一致性缺失）
POST /rest/v1/rpc/{fn} 带 apikey+JWT，body {"_user_id":"<任意UUID>",...}：
- has_role(_user_id,_role)：返回他人角色 → 越权信息泄露
- completed_usd_volume(_user_id)：返回他人累计美元交易额
阳性+阴性对照（本人/peer/目标）证明返回随目标变化，非固定值。

## 3. UUID 来源收割面（按命中率排序，均实测）
1. 对 authenticated 开放的配置/审计表 *_by 字段（referral_settings.updated_by 命中管理员 UUID）
2. 公开参考表 rates/fx_rates/display_currencies 的 updated_by → 本目标全为 null（自动任务落库，无人工 UUID）
3. referral_winners/referrals/leaderboard 等社交面 → 空库时无用
4. auth API（GoTrue）→ 无用户枚举端点（死路）
⚠️ 若 1-3 全空/为 null 且无其他来源，预言机无法批量喂 UUID，升级即封顶。

## 4. 提权负面情报（card2cash.exchange，2026-11-05 实测）
- 17 个 admin_* RPC（含 admin_list_admin_ids/admin_set_admin/admin_credit_user/admin_reveal_bank_account）全部 security definer 内部校验 → 400 P0001 "Not authorised"，无漏网函数
- apply_fx_batch / auto_review_submitted_trades → 403 42501（连 EXECUTE 都未授予 authenticated）
- 29 张表 RLS 全部仅放行本人行（anon+authenticated 双身份复核）；写路径/on_conflict/嵌套查询全封死
- 注册元数据注入、user_roles 自提权、JWT alg 混淆、refresh 重用、recovery redirect 劫持全被拒

## 判定口径
预言机类漏洞的影响上限 = 确认身份 + 对【已知】UUID 的属性查询 + schema 知识；要升级为拖库必须先找到"任意他人 UUID"的枚举来源，否则止步 info-leak/low，不要硬打。