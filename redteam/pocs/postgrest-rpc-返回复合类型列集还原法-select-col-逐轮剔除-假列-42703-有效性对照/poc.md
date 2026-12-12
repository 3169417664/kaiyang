# PostgREST RPC 复合返回类型列集还原 + representation 失效负面情报

## 1. 列集还原（省请求的收敛法）

前提：RPC 可调用且当前返回空集（例如 `{"user_id":X,"delta":0}` → `200` + `[]`），
仅带前端 anon JWT（`apikey` + `Authorization: Bearer` 双头），**必须 `--noproxy '*'` 直连**。

```bash
SB=https://<REF>.supabase.co; ANON='<现取>'
AH=(-H "apikey: $ANON" -H "Authorization: Bearer $ANON" -H 'Content-Type: application/json')

# 步骤 0（不可省）：判据有效性对照——假列必须 42703
curl -sS --noproxy '*' -X POST "$SB/rest/v1/rpc/<fn>?select=zzz_not_a_col_zz" "${AH[@]}" -d '{"...":0}'
#  → 400 {"code":"42703","message":"column pgrst_call.zzz_not_a_col_zz does not exist"}
# 若假列返回 200，说明该 RPC 的投影未被校验，本判据不可用，直接放弃这条路。

# 步骤 1：候选列全量批测（一次）
curl -sS --noproxy '*' -X POST "$SB/rest/v1/rpc/<fn>?select=balance,amount,user_id,id,email,status,created_at,updated_at,points,total" "${AH[@]}" -d '{"...":0}'
#  → 200 = 全部存在，一次收工
#  → 400 42703 = message 直接点名第一个不存在的列

# 步骤 2：把报错列剔除，剩余再批测，逐轮收敛（每轮 1 发）
```

实测（`public.update_user_balance`，22 列候选 / 8 发收敛）：

| 列 | 结果 |
|---|---|
| balance / email / id / created_at / updated_at | **200 存在** |
| amount / status / points / total / user_id | 42703 不存在 |
| wallet_balance / referral_balance / credits | 42703 不存在 |

**判读价值**：
- 返回列集 = 该函数 `RETURNS TABLE(...)` 的真实结构 ⇒ 直接看出它读/写哪张表。
- 若返回列**不含**主键（本例不含 `user_id`）⇒ 该函数多半不是按你传入的 id 定位行，
  「调用 200 + 空集」不能用「行不存在」解释，要另找定位键。
- 若含 `email` + `balance` ⇒ 目标表含有这两个业务字段，是钱包类表的强指纹。

**注意**：`GET /rest/v1/`（OpenAPI 描述）在多数实例对 anon 返回 `401`（本例 401/101B），
不要指望它，直接用 select 投影 oracle。

## 2. 负面情报：`Prefer: return=representation` 对 RPC SETOF 不可靠

```bash
curl -sS --noproxy '*' -X POST "$SB/rest/v1/rpc/<fn>" "${AH[@]}" \
  -H 'Prefer: return=representation' -d '{"user_id":19090,"delta":0}'
```

实测三次（uid 19090 ×2、19135 ×1）：`200` / `2B` / `md5 d751713988987e9331980363e24189ce` / `[]`，
且响应头**没有** `Preference-Applied`、`Content-Range` 恒为 `*/*`。

⇒ 该 Prefer 没有被应用到 RPC 结果集。因此：

- **正面**：真回吐非空行时，仍是极强的「命中行」证据（PostgREST 会序列化该行）。
- **反面**：回 `[]` **不能**判「零行命中」——也可能是 Prefer 根本没生效。
  要区分，必须靠**可观测副作用**：写前后各读一次业务接口（本例
  `GET https://www.payforchat.com/api/users/referrals`，自控 Cookie），逐字节比对。
- 别把 `return=representation` + `[]` 单独写成「行级不可命中」的铁案，只能写「未取得行级证据」。

## 3. 与 GET 只读事务判据的组合（三判据）

| 判据 | 请求 | 阳性读法 |
|---|---|---|
| ① EXECUTE 归属 | POST 真形参 + `"\u0000"` 值 | `400 22P05`（不是 42501）= 已过 EXECUTE |
| ② 体内有无写 | **GET** 同 URL + query 形参 | `405` + body `{"code":"25006","message":"cannot execute UPDATE in a read-only transaction"}` = 体内 UPDATE 在执行路径、无 EXCEPTION 兜底 |
| ③ 列集 | POST `?select=<col>` | `200` 存在 / `400 42703` 不存在 |
| ④ 行级 | POST + `Prefer: return=representation` | **非空行**才算命中；`[]` 不是阴性证明（见 §2） |

②③ 是本文件新增的两条，①④ 见 kb#27760 / kb#27757。