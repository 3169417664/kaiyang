# New API 系 /api/user/withdraw：额度校验失败后仍写回 alipay 收款字段

## 一、一句话结论

`POST /api/user/withdraw` 在**额度校验失败**（`quota<0` 或 `quota>可用余额`）时，
虽然返回 `{"success":false}`，但**已经**把请求体里的 `alipay_account` / `alipay_real_name`
写进了当前用户记录（users 行）。

- `bind` 失败（缺字段）与**格式**校验失败分支**不产生写入**，
- 额度校验失败分支**产生写入**（负数与超余额两分支共 16 发全部一致）。

⇒ 写入点精确定位在「**字段格式校验之后、额度校验之前**」，是 handler 中途 save 的顺序缺陷。

影响边界很窄：只改到会话本人的这两列，不跨用户、不改 role/quota/group/status、
不产生提现单、不产生资金变动 ⇒ 定 **low**。

## 二、前置条件

1. 一个普通账号会话（`role=1` 足够）。
2. 请求头带 session cookie 与 `New-Api-User: <uid>`。
3. 直连源站（`curl --noproxy '*'`），每发轮换随机 `X-Forwarded-For` 避开 CriticalRateLimit。

## 三、复现

```bash
H=http://<host>:<port>

# 0) 基线
curl -sS --noproxy '*' -b cj.txt -H "New-Api-User: <uid>" "$H/api/user/self" -o self_before.json
python3 -c "import json;d=json.load(open('self_before.json'))['data'];print(d['alipay_account'],d['alipay_real_name'],d['role'],d['quota'])"
# → zz35287@test.invalid  Zz Test  1  0

# 1) 触发额度校验失败（负数分支）
curl -sS --noproxy '*' -b cj.txt -H "New-Api-User: <uid>" -H 'Content-Type: application/json' \
  -H "X-Forwarded-For: <随机公网IP>" -X POST "$H/api/user/withdraw" \
  -d '{"quota":-500000,"alipay_account":"PPNEG@test.invalid","alipay_real_name":"Pp Neg"}'
# → HTTP 200 / 55B  {"message":"提现额度必须大于0","success":false}

# 2) 回读：字段已被改写
curl -sS --noproxy '*' -b cj.txt -H "New-Api-User: <uid>" "$H/api/user/self" -o self_after.json
# → alipay_account: zz35287@test.invalid → PPNEG@test.invalid
#   alipay_real_name: "Zz Test" → "Pp Neg"
#   role=1 / quota=0 / group=default / status=1 均未变

# 3) 对照组 A：binding 失败（缺字段 / quota=0）→ 不写库
curl -sS --noproxy '*' -b cj.txt -H "New-Api-User: <uid>" -H 'Content-Type: application/json' \
  -X POST "$H/api/user/withdraw" -d '{"quota":0,"alipay_account":"X@test.invalid","alipay_real_name":"X"}'
# → {"message":"无效的请求数据","success":false}；self diff = {}

# 4) 对照组 B：格式校验失败 → 不写库
curl -sS --noproxy '*' -b cj.txt -H "New-Api-User: <uid>" -H 'Content-Type: application/json' \
  -X POST "$H/api/user/withdraw" \
  -d '{"quota":500000,"alipay_account":"not-an-email-or-phone","alipay_real_name":"Zz Test"}'
# → {"message":"支付宝账户必须是有效的手机号或邮箱","success":false}；self diff = {}

# 5) 超余额分支同样写库
#    {"quota":500000,"alipay_account":"...","alipay_real_name":"..."}
#    → {"message":"提现额度不能大于可用额度","success":false}  + alipay 两字段已变（15 发字段级变体一致）

# 6) 回滚（必做）
curl -sS --noproxy '*' -b cj.txt -H "New-Api-User: <uid>" -H 'Content-Type: application/json' \
  -X POST "$H/api/user/withdraw" \
  -d '{"quota":500000,"alipay_account":"<原值>","alipay_real_name":"<原值>"}'
# → "提现额度不能大于可用额度" 但仍把两字段写回原值（正好用作回滚）
```

## 四、判据

| 观测 | 含义 |
|---|---|
| 额度类拒绝（`success:false`）后 `alipay_account`/`alipay_real_name` 改变 | 缺陷成立（核心） |
| 同一拒绝后两字段逐字相同 | 本条不成立 |
| 缺字段/格式非法分支 **无** diff | 写入点位于格式校验之后 |
| 15 发字段级变体（role/group/aff_quota/status/id/user_id/嵌套 user）变化字段并集恒为这两列 | 不是 mass assignment，只是同一 save 带出的两列 |
| A 带 `id=<B>` / `user_id=<B>` / 嵌套 `user:{id:<B>}` → B 自读 15 字段 diff 全空 | 不跨用户 |
| `GET /api/user/withdrawalrecords` → `records=[] total=0`，quota 恒 0 | 无提现单、无资金变动 |

## 五、影响与边界（为什么是 low）

1. **数据完整性**：用户被服务端明确拒绝的提现请求，仍会静默改掉其收款账户信息。
   若客户端把上一次输入（含笔误、他人账号）随请求提交而被拒绝，档案会被写上失败请求的值，
   下一次真实提现可能打到错误收款人 —— 资金**指向**被静默变更。
2. **潜在放大**：写入点在额度校验之前；若后续版本把扣款/建单移到额度校验之前，
   同一顺序缺陷会放大为「拒绝但已扣款」。
3. **不是 mass assignment**：`role` / `quota` / `aff_quota` / `group` / `status` / `access_token`
   全部改不动（PUT /api/user/self 的 Omit 白名单生效）。
4. **不是 IDOR**：跨用户 3 发全部零变化。

## 六、失败时的常见原因

1. 缺 `New-Api-User: <uid>` 头 → 401 或读到别人/空数据。
2. 该版本 users 表无 `alipay_account` 列 → 字段被丢弃，看不到写入（换"真实存在的收款列名"再试）。
3. 被 CriticalRateLimit 429 → 每发轮换随机 `X-Forwarded-For`，串行间隔 ≥1.5s。
4. 用 `quota=0` 测试 → 落进了 binding 失败分支，什么也证明不了；必须用**能过格式校验但过不了额度校验**的值。
5. 请求体里 `alipay_account` 不是合法邮箱/手机号 → 被格式门拦下，同样不写库。

## 七、修复建议

把 `alipay_*` 的落库移到所有校验（含额度）全部通过之后，或改为先校验后 `Save` 的单点事务写入；
失败分支一律不得产生任何持久化副作用。