# OnePlace marketplace-api PUT /app/api/v1/profile —— dateOfBirth 只校验正则、不校验日历真实性与年份范围

## 0. 结论一句话
`UpdateProfileRequest.dateOfBirth` 的服务端校验终点是格式正则：
`^(0[1-9]|[12][0-9]|3[01])/(0[1-9]|1[0-2])/\d{4}$`
即「日 01-31、月 01-12、年 4 位数字」，不判断日期是否存在（31/02）、不限年份上下界（0000 / 9999）。
三类非法日期全部 200 落库，构成写面输入校验缺失 / 账号合规属性污染。

## 1. 前置条件
- BASE = https://marketplace-api.oneplace-platform.com（移动端 REST，路径前缀 `/app/api/v1`）
- 网关 `X-API-Key`：App 内置常量，从客户端内存或流量取；本条实测值已脱敏为 `<REDACTED>`（现取姿势见 kb#1059）
- 任一自有账号的 Bearer access token（注册免费，任意邮箱，无需 KYC）
- 执行机必须直连：`curl --noproxy '*'`（走本机 mitm 代理会被改写成 403/代理页，是最常见的假阴性）
- 请求头 `Content-Type: application/json`

## 2. 契约面（生产 OpenAPI /app/api/v3/api-docs 原文）
```json
"UpdateProfileRequest": {
  "dateOfBirth": {
    "type": "string",
    "pattern": "^(0[1-9]|[12][0-9]|3[01])/(0[1-9]|1[0-2])/\\d{4}$"
  }
}
```
该正则本身不排除 31/02，也不限年份上下界 —— 服务端实现与契约一致，未见正则之后的二次校验。

## 3. 四步复现（bash + curl）
```bash
TARGET='https://marketplace-api.oneplace-platform.com'
KEY='<REDACTED>'
EMAIL='<SELF_EMAIL>'          # 自助注册的自有账号
PASS='<REDACTED>'
H_JSON=(-H "X-API-Key: $KEY" -H 'Content-Type: application/json')

# ① 取 Bearer（进入写面的前置）
AT=$(curl -sS --noproxy '*' -X POST "$TARGET/app/api/v1/auth/login" "${H_JSON[@]}" \
  -d "{\"email\":\"$EMAIL\",\"password\":\"$PASS\",\"deviceInfo\":\"artex-probe\",\"appVersion\":\"1.3.0\"}" \
  | python3 -c 'import sys,json;print(json.load(sys.stdin)["data"]["accessToken"])')
H_AUTH=(-H "X-API-Key: $KEY" -H "Authorization: Bearer $AT" -H 'Content-Type: application/json')

# ② 不存在的日历日期：1990 年 2 月只有 28 天
curl -sS --noproxy '*' -X PUT "$TARGET/app/api/v1/profile" "${H_AUTH[@]}" \
  -d '{"dateOfBirth":"31/02/1990"}' -w '\n%{http_code} %{size_download}\n'

# ③ 年份上界
curl -sS --noproxy '*' -X PUT "$TARGET/app/api/v1/profile" "${H_AUTH[@]}" \
  -d '{"dateOfBirth":"31/12/9999"}' -w '\n%{http_code} %{size_download}\n'

# ④ 年份下界（公元 0 年）
curl -sS --noproxy '*' -X PUT "$TARGET/app/api/v1/profile" "${H_AUTH[@]}" \
  -d '{"dateOfBirth":"01/01/0000"}' -w '\n%{http_code} %{size_download}\n'

# ⑤ 持久化判据：必须再读一次，区分「仅回显」与「真落库」
curl -sS --noproxy '*' "$TARGET/app/api/v1/profile" "${H_AUTH[@]}" -w '\n%{http_code} %{size_download}\n'

# ⑥ 阳性对照：格式错误应被拒，证明终点是正则层而非完全不校验
curl -sS --noproxy '*' -X PUT "$TARGET/app/api/v1/profile" "${H_AUTH[@]}" \
  -d '{"dateOfBirth":"00/00/0000"}' -w '\n%{http_code} %{size_download}\n'

# ⑦ 复位（避免污染账号、干扰同账号并行测试）
curl -sS --noproxy '*' -X PUT "$TARGET/app/api/v1/profile" "${H_AUTH[@]}" \
  -d '{"dateOfBirth":"01/01/1990"}' -o /dev/null -w '%{http_code}\n'
```

## 4. 判据（实测回显）
| 步骤 | 请求体 | 实测结果 |
|---|---|---|
| ② | `{"dateOfBirth":"31/02/1990"}` | 200 / 526B `{"code":"200","reason":"PROFILE_UPDATED","success":true,"data":{...,"dateOfBirth":"31/02/1990",...}}` |
| ③ | `{"dateOfBirth":"31/12/9999"}` | 200 / 526B 同结构，`data.dateOfBirth="31/12/9999"` |
| ④ | `{"dateOfBirth":"01/01/0000"}` | 200 / 526B 同结构，`data.dateOfBirth="01/01/0000"` |
| ⑤ | GET /v1/profile | 200 / 487B，`data.dateOfBirth="01/01/0000"` ⇒ 跨请求持久化，不是仅回显 |
| ⑥ | `{"dateOfBirth":"00/00/0000"}` | 400 / 237B `{"code":"400","reason":"BAD_REQUEST","data":{"dateOfBirth":"Date of birth must be in DD/MM/YYYY format"}}` |
| ⑥' | `{"dateOfBirth":"1990-01-01"}` | 400 / 237B 同文案 |

判定链：格式对但日历不存在 / 年份荒谬 → 200 落库；格式不对 → 400。缺陷点精确定位在「正则之后没有 Calendar 语义校验与年份范围校验」，而非「完全不校验」。

## 5. 失败时的常见原因
- **403 / 代理页 HTML**：没加 `--noproxy '*'`，请求被本机代理改写 → 加 `--noproxy '*'`（或 python requests `trust_env=False`）。
- **401 `Access token is required`（约 174B）**：只带了 X-API-Key 没带 Bearer。
- **401/403 网关层**：X-API-Key 过期或该 key 已被轮换 → 重新从客户端内存/流量现取（勿抄死值）。
- **400 `Malformed JSON request, Parsing error`**：Jackson 严格 DTO，包内出现 `accountId`/`role`/`accountType`/`isVerified`/`kycStatus`/`balance`/`emailVerified` 等未知字段会整包拒绝 —— 这是 DTO 白名单生效，不是校验缺失。
- **字段值没变**：显式传 `null` 是「不修改」语义（200 但值不变），要测缺陷必须传具体的非法字符串。
- **误判为「已影响下单/年龄门」**：全量 OpenAPI（48 schema + 全部 paths）中 `dateOfBirth` 只在本 DTO 出现 1 次，无 age/isAdult/eligib 字段，契约面找不到消费点 → 不要声称已影响下单资格，按「写面输入校验缺失/数据完整性」定 low。

## 6. 影响边界（不夸大）
- 所有 PUT 均需 X-API-Key + Bearer；`UpdateProfileRequest` 无 `accountId` 字段 → 只能改自己账号，无横向改他人面。
- 实际影响：可写入不存在的日期与公元 0 / 9999 年，污染账号合规属性；一旦后续 KYC/年龄门上线，或对账/风控依赖该字段，历史脏数据可直接绕过年龄判定。按写面输入校验缺失定 low。

## 7. 同轮阴性对照（说明其余字段校验完整，本条只针对 dob）
- `gender="male"/"HACK"` → 400 / 227B「Gender must be MALE, FEMALE, or OTHER」（大小写敏感白名单）
- `preferredLanguage="EN"/"zz"/"../../etc/passwd"` → 400 / 245B「Preferred language must be en, ar, am, or de」
- `firstName` 64 字符 → 200；65 字符 → 400 / 233B「First name must not exceed 64 characters」
- mass-assignment（role/accountType/isVerified/kycStatus/balance/country/emailVerified/permissions）→ 400 / 241B「Malformed JSON request, Parsing error」
- 显式 null（gender/dateOfBirth/preferredLanguage 全 null）→ 200 但三字段值全不变化

## 8. 素材落盘
执行机 main-gray.ptr.network（Linux，bash/curl，`--noproxy '*'`），2026-11-10 13:11–13:14 UTC，产物 /root/artex/data/tasks/182/i60960/（SUMMARY.md + 01..26_*.body）；权威 DTO 取自生产 OpenAPI 落盘副本 i51656/apidocs_origin.json。