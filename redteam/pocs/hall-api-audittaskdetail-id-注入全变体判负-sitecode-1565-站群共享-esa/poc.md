## 复现
前置（匿名可得）：
```
POST /hall/api/gohal/getSysInfo {} → data.token=b2e3d672-9d88-47a7-81b4-9d7ffc62054f
K1 = md5(token + md5(token))[2:18] = 46233ef7d5e864a0 ; IV=5421698523412578 ; AES-128-CBC
头：siteCode:1565 / domain:87432530.vip / platformType:5 / currency:CNY / language:zh-CN / x-data-mode:chipher
token 头：完全删除
```

### ① 基线三档（逐字节同形）
```
GET /hall/api/finance/certify/auditTaskDetail?id=999999999  → 200 / 71B {"errorCode":41050,"code":0,"msg":"数据未找到"}
GET .../auditTaskDetail?id=                                 → 200 / 71B 同 sha eff9274157c1b52f
GET .../auditTaskDetail?id=abc                              → 200 / 71B 同 sha
```
⇒ id 走强类型解析，非数字不进 SQL 片段。

### ② 布尔/时间盲：边缘层全拦（9 发同 sha）
| 载荷 | 响应 |
|---|---|
| id=1 AND 1=1 | 403 / 13B 「403 forbidden」sha=0f9acc04dbac5096 |
| id=1 AND 1=2 | 403 / 13B 同 sha |
| id=999999999 OR 1=1 | 403 / 13B 同 sha |
| id=999999999 OR 1=2 | 403 / 13B 同 sha |
| id=1/**/AND/**/1=1 | 403 / 13B 同 sha |
| id=SLEEP(3) | 403 / 13B 同 sha（0.26s，无延时） |
| id=1 %41ND 1=1 | 403 / 13B 同 sha |
| id=1 aNd 1=1 | 403 / 13B 同 sha |
| id=1 \|\| 1=1 | 403 / 13B 同 sha |

该 sha 与 KB#638（ayassesbd.dbsessay.com siteCode 1932）记录的 403 档**完全同值** ⇒ 同一 ESA 规则集，跨站复用。

### ③ 等价入口复核（排除单 vhost 假阴性）
jisu8743houd008 / 999tangtoc09 / 153.43.238.36 三入口 getSysInfo 的 token 与 houd87 逐字符一致（同后端）；各 3 发：基线 200/71B、AND 1=1 与 1=2 均 403/13B 同 sha ⇒ 403 是共享边缘层。

### ④ 引号/类型/零值
| 载荷 | 响应 |
|---|---|
| id=1' | 200/71B 数据未找到 同 sha |
| id=1'' | 200/71B 同 sha |
| id=1/0 | 200/71B 同 sha |
| id=0x10 | 200/71B 同 sha |
| id=2147483648 | 200/71B 同 sha |
| **id=0 / id=00** | **200/97B「解析包异常(error : <16hex>)」sha=cff0854a81175147** |

id=0 档与同 action POST 空体 97B 逐字节同形 ⇒ 零值等同「未提供」，进反序列化失败分支。

### ⑤ 假阳性陷阱
`id=1 && 1=1` → 200/71B 放行档。看似绕过 WAF，实为 `&` 是 query 分隔符，载荷被切成 `id=1` + 空 + `1=1`，注入片段未进入 id 值域。**用 && / & 作 WAF 绕过判据 = 假阳性**。

## 结论
该参数位不构成 SQL 注入/类型混淆面：无真假分叉、无字符串拼接痕迹（无 SQLSTATE/ORA-/MySQL/pg_/syntax error）、无时间分叉（各档 0.24~0.55s 交叠）。历史 i25631 已覆盖 abc/空/浮点/负数/int64 上界/超 int64/数组/逗号/前导零/尾随空格/5 个参数名候选/雪花 ID 邻域，累计 35+ 发零梯度。

## 证伪条件
① 任一入口 AND 1=1 与 1=2 两档互异 → 布尔不可辨失效；
② 引号/除零/int32 任一载荷离开 71B 档或出现 SQL 语法错误原文 → 无字符串拼接失效；
③ SLEEP(3) 出现 ≥3s 线性延时 → 时间盲失效；
④ id=0 与 POST 空体不再同档 → 零值语义失效。