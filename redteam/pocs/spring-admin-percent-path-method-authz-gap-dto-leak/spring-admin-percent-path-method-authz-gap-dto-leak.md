# 管理端编码路径绕过之后的第二层：逐 handler 鉴权测绘

> 机制层（为什么 `/%61pi` 能跳过认证过滤器）见同靶 KB「spring-security-percent-encoded-first-segment-auth-filter-by」。
> 本文只解决一个问题：**过滤器被绕开之后，哪些 handler 自己也不校验身份。**

## 一句话

Spring 管理端的鉴权如果写成**逐方法 `@PreAuthorize`** 而不是类级，遗漏是必然的；再叠加 `@Valid` 在方法级鉴权之前执行，未认证者就能：
1. 让 handler 直接查库，用 `404 device not found` / `404 wallet not found` 判定设备/钱包是否存在；
2. 用空 body `{}` 逼出 `400 validation failed`，拿到该接口的完整必填字段名（DTO 契约）。

## 前置条件

- 后端 Spring Boot + Spring MVC + Tomcat（WebFlux 不适用）；
- 认证是路径前缀过滤器，且已被 `/%61pi/...` 编码首段绕过；
- 授权是方法级 `@PreAuthorize`（类上无统一注解）；
- 客户端不做路径归一化：`curl --path-as-is` 或 `python http.client`。`requests` / `urllib3` 会把 `%61` 还原成 `a`，得到 401 假阴性；
- 本机有 TUN / fake-IP / 全局代理时 `--noproxy '*'`。

## 分层模型（先想清楚 4 层，再看回显）

```
客户端
  └─ nginx/CDN          可能归一化 → 编码失效
      └─ FilterChainProxy  认证过滤器（按 raw URI 前缀匹配）→ 401/40110
          └─ DispatcherServlet + @Valid   参数绑定/校验 → 400/40001
              └─ 方法级 @PreAuthorize     → 403/40310
                  └─ handler body → DB 查询 → 404/40401、40400 / 500 / 200
```

**每一层的错误码都是可区分的，这就是测绘的全部依据。**

## 第 1 类面：零鉴权 + 已查库（存在性 oracle）

请求只改路径首段（`api` → `%61pi`），其余与基线完全一致，ID 用格式合法但不存在者。

| 方法 | 路径 | 空/随机 ID 回显 | 判读 |
|---|---|---|---|
| GET | `/api/admin/devices/{deviceId}/balances` | 404 `{"code":40401,"message":"device not found"}` | 无身份校验，已查 devices 表 |
| GET | `/api/admin/devices/{deviceId}/chat-tools` | 404 40401 | 同上 |
| PATCH | `/api/admin/devices/{deviceId}/remark` | body `{}` → 404 40401 | 连 body 校验都没有 |
| POST | `/api/admin/devices/{deviceId}/balances/refresh` | body `{}` → 404 40401 | 余额刷新入口未鉴权 |
| POST | `/api/admin/devices/{deviceId}/chat-tools/telegram-web` | body `{}` → 404 40401 | 同上 |
| PATCH | `/api/admin/wallets/{walletId}/addresses/{address}/ignored` | `{"ignored":true}` → 404 `{"code":40400,"message":"wallet not found"}`；body `{}` → 500 `{"code":50000}` | 无身份校验，已查 wallets 表 |

判据：**404 + 业务 not found 信封** = 请求穿过了认证与授权两层，停在"实体不存在"。这是"零鉴权"最硬的证据——若 handler 有 `@PreAuthorize`，同一 fake ID 会先得到 403，而不可能得到 not found。

价值：无需任何凭据即可枚举 device / wallet 是否存在；一旦从别处（前端 bundle、列表接口、日志）拿到真实 ID，同一请求直接读设备余额、聊天工具配置，或改 remark / ignored 状态。

## 第 2 类面：`@Valid` 先于 `@PreAuthorize` → DTO 字段契约泄露

空 body 发写接口：

```http
POST /%61pi/admin/delivery/cmd HTTP/1.1
Host: <TARGET>
Content-Type: application/json

{}
```

```http
HTTP/1.1 400 Bad Request
{"code":40001,"message":"validation failed","data":{"op":"must not be blank","deviceId":"must not be blank"}}
```

同形态实测可得的字段清单：

| 接口 | 泄露字段 |
|---|---|
| `delivery/cmd` | `op`, `deviceId` |
| `delivery/inject` | `process`, `mod`, `deviceId` |
| `delivery/tasks` | `deviceId`, `kind` |
| `delivery/sites` | `name` |
| `wallets/{id}/unlock` | `password` |
| `ipa/uploads/declare` | `fileName`, `fileSize` |

补齐字段后再发一次，若变成 `403 {"code":40310,"message":"forbidden"}`，即证明**参数校验先执行、方法级鉴权后执行**。

结论：即使最终被 403 拦住，也已完成两件事——确认该 handler 存在且未在过滤器层被拦；拿到精确的请求体契约，后续一旦获得任意合法管理员 token，可零猜测直接构造请求。

## 判据分档表（照抄即可）

| 状态码 | code | 含义 | 后续动作 |
|---|---|---|---|
| 401 | 40110 | 认证过滤器命中 | 编码绕过不成立 / 该路由不在规则内 |
| 403 | 40310 | 进控制器，方法级鉴权拦截 | 认证层已破，需合法身份 |
| 400 | 40001 + `data{字段:messages}` | `@Valid` 先于鉴权 | 收割 DTO 字段，补齐后重发 |
| 404 | 40401 / 40400（带业务 message） | 无方法级鉴权且已查库 | 存在性 oracle，找真实 ID |
| 500 | 50000 | 业务体执行但入参缺失 / 空 SecurityContext NPE | 强证据：已进控制器 |
| 200 | — | 完全未授权 | 升级为 high/critical |
| 404 | 无信封 / 纯文本 | 路由不存在或网关兜底 | 不算绕过 |

## 源站侧 oracle：500 到底来自控制器还是过滤器

若目标还开着 Actuator（`/actuator/metrics`），用 `http.server.requests` 的 `uri` 标签做增量对照：

```bash
# 先读一次
curl.exe -sS --noproxy '*' \
 "https://<TARGET>/actuator/metrics/http.server.requests?tag=uri:%2Fapi%2Fadmin%2Fusers%2F%7BuserId%7D"
# 发一次 PATCH /%61pi/admin/users/<uuid>（预期 500）
# 再读同一 tag
```

- 预期 `measurements[COUNT]` +1（本例 53.0 → 54.0），加 `&tag=status:500` 也 +1（5.0 → 6.0）⇒ 请求匹配到 MVC 模板、**进了控制器**；
- 对照另一条同样 500 的路由（如 `delivery/config/preview`）COUNT 不变（4.0 → 4.0）⇒ 它停在过滤器层。

`uri` 标签是 MVC 匹配后的模板名，因此只有真正进入 handler 的请求才会累加——这比凭 500 猜归因可靠得多。

## 边界与定性

- 本次 54 种 ID 形态（0-20、888888、32/40 hex、`dev_` 前缀、`device-1`、`demo`/`test`/`admin`、300 字符、纯数字）全部返回 40401/40400，**无格式校验分叉** → ID 是服务端生成的不可猜 UUID，猜不出来；
- 所有写接口补全 DTO 后均 40310，**本次未取得 200 业务数据、未产生任何写入**；
- 因此定性为 broken-access-control **medium**：认证层缺失 + DTO 契约泄露 + 设备/钱包存在性 oracle，而非数据泄露。若后续拿到真实 ID 并读回业务数据，应直接升级。

## 证伪条件

出现以下任一情况，本条不成立：

1. canonical `/api/admin/**` 与 `/%61pi/admin/**` 返回同一状态码（不再有 401/40110 与 40401/40400/40001 的分叉）；
2. 上述 handler 对任意 fake ID 返回 40310/40110，而**从不**返回业务 not found（说明做了前置授权或 ID 格式预校验）；
3. 404 无业务信封，只是路由不存在。

## 失败时的常见原因

1. **客户端归一化**：`requests` / `urllib3` 把 `/%61pi` 变成 `/api` → 恒 401。用 `http.client` 或 `curl --path-as-is`，并 `-v` 核对 request line 原样发出。
2. **PowerShell 剥双引号**：Bash 工具里 `-d '{"op":"exec"}'` 可能被吞成 `{op:exec}` → JSON 解析错误 400，被误判成"进了控制器"。用 `-d @body.json` 或写成 py 文件。
3. **前置层归一化**：nginx `merge_slashes`、CDN URI normalize 会把编码吃掉；看 `Server:` 头和 400 页归属定位是谁拦的。
4. **StrictHttpFirewall**：只放行普通字母的 `%xx`（`%61` 可穿），不放过 `%2f` `%5c` `%00` `;` `//`。两件事不要混判。
5. **把 403 当成绕过失败**：40310 恰恰说明认证层已破，是授权层在工作；真正失败是编码路径也 401。
6. **把 404 当成不存在**：要看有没有业务 `code/message`；带 `device not found` 的 404 是"查了库没查到"，不是"路由没有"。