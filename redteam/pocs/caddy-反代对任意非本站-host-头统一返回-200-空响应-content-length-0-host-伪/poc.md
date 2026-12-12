# Caddy 反代对任意非本站 Host 头统一返回 200 空响应：Host 伪造类探测的系统性假阳性源

## 一、一句话结论

目标 443 由 **Caddy** 反代，对**所有路径**、**任意非本站 Host 头**（`localhost` / `127.0.0.1` / `localhost:3000` / `internal` / `cron` / `<brand>-internal` 等）统一返回：

```http
HTTP/2 200
server: Caddy
content-length: 0

（空 body，0 字节）
```

而不是 `421 Misdirected Request` / `404` / `403`。

**请求根本没到应用层**。任何以「Host 头伪造后状态码 200 = 绕过成功」为判据的探测，都会在本类目标上产生**系统性假阳性**。

## 二、核心判据（先记这一条，能省整批误报）

**假阳性指纹（四条同时成立）：**
1. `status == 200`
2. `content-length: 0`（body 0 字节）
3. 响应头只有 `server: Caddy`（无 `content-type`、无 `access-control-*`、无 `vary`、无 `set-cookie`）
4. 换任意非本站 Host 均同形

**真阳性必须满足其一：**
- body 非空且含业务 JSON / HTML / 数据；
- 或状态码与正常 Host 下的应用层基线**不同**，且伴随可观测的状态变化（写入、订单流转、数据回显）。

> 只看状态码 = 必误判。本次 8 组 Host 变体全部 `200/0B`，若不做 `body_len` 校验就会误判「订单 retry 门被打开」。

## 三、前置条件

- 无（零凭据、零会话）。
- `curl --noproxy '*'` 直连；走代理会被改写响应头，看不到 Caddy 原始形态。
- 准备一条**有明确应用层基线**的路径（本例 `POST /api/orders/retry` 正常 Host 下 401/31B；`GET /api/settings` 正常 Host 下 200/10626B）。没有基线就无法证明「分叉」。

## 四、复现步骤（真实请求 / 真实回显）

```bash
T=https://<target>
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'
```

### 步骤 0 —— 正常 Host 基线（必须先做）

```bash
curl -sS --noproxy '*' -A "$UA" -X POST "$T/api/orders/retry" \
  -H 'Content-Type: application/json' -d '{"order_id":"TESTTEST"}' -D - -o /dev/null
# 期望：HTTP/2 401
# content-type: application/json
# {"error":"access control validation"}   （31B）

curl -sS --noproxy '*' -A "$UA" "$T/api/settings" -o /dev/null -w '%{http_code} %{size_download}\n'
# 期望：200 10626
```

### 步骤 1 —— 只改 Host，看是否分叉

```bash
curl -sS --noproxy '*' -A "$UA" -X POST "$T/api/orders/retry" \
  -H 'Host: localhost' -H 'Content-Type: application/json' \
  -d '{"order_id":"TESTTEST"}' -D - -o /tmp/h1.txt
# 实测：HTTP/2 200
# alt-svc: h3=":443"; ma=2592000
# server: Caddy
# content-length: 0
# body: 0 字节
```

### 步骤 2 —— 跨路径一致性 + 无数据泄露

```bash
curl -sS --noproxy '*' -A "$UA" -H 'Host: localhost' -D - -o /dev/null "$T/api/settings"
# 实测：200 / server: Caddy / content-length: 0 / body 空
# 对照：正常 Host 同路径 200 / 10626B 全量配置

curl -sS --noproxy '*' -A "$UA" -H 'Host: localhost' "$T/" -w '%{http_code} %{size_download}\n'
# 实测：200 0
```

### 步骤 3 —— Host 变体矩阵（一次跑全）

```bash
for H in localhost localhost:3000 127.0.0.1 127.0.0.1:3000 internal cron <brand>-internal; do
  printf '%-24s ' "$H"
  curl -sS --noproxy '*' -A "$UA" -H "Host: $H" "$T/api/settings" \
    -o /dev/null -w '%{http_code} %{size_download}\n'
done
# 实测 7 组全部 200 0
# 对照 Host=<真实域名> → 200 10626
```

### 步骤 4 —— 源站 :3000 对照（证明现象只在 Caddy 层）

```bash
curl -sS --noproxy '*' -X POST "http://<ORIGIN>:3000/api/orders/retry" \
  -H 'Host: 127.0.0.1' -H 'Content-Type: application/json' \
  -d '{"order_id":"TESTTEST"}' -D - -o /dev/null
# 实测：HTTP/1.1 401 Unauthorized
# {"error":"access control validation"}  （31B）
```

判据：同一 Host 伪造在源站端口被正常送进应用层（仍 401），说明空 200 **只发生在 Caddy 的默认站点**，不是应用层行为。

## 五、判据表

| 观测 | 含义 |
|---|---|
| 正常 Host：retry → 401/31B，settings → 200/10626B | 应用层基线成立 |
| Host=localhost：retry → 200/0B，settings → 200/0B，/ → 200/0B | Caddy 层空响应，未到应用层 |
| 7~8 组 Host 变体全部 200/0B | 默认站点无条件匹配，非个别 Host 特例 |
| 响应头只有 `server: Caddy`，无 `content-type`/`access-control-*`/`vary` | 假阳性指纹齐全 |
| 源站 :3000 同 Host 伪装仍 401/31B | 现象属反代层默认站点，不是应用绕过 |
| 空 200 中无任何 JSON/HTML/配置数据 | 无数据泄露 |

## 六、影响与边界（别夸大）

**这是 low，不是 high/critical：**

- ❌ 不构成非预期访问：空响应体不含任何数据；`/api/settings` 的配置在 Host 伪造下取不回；`/api/orders/retry` 未被执行，无订单状态变化。
- ❌ 不是应用层鉴权绕过，也不是 Host 头注入。
- ✅ 真实危害是**探测判据污染**：任何以「Host 伪造 → 200」为成功信号的测试都会误报；本次若不校验 `body_len` 会得出「retry 门被打开」的错误结论。
- ✅ 属于反代加固缺失：Caddy 缺少 catch-all 默认站点拒绝，应返回 `421 Misdirected Request` 或 `404`。

## 七、失败时的常见原因 / 别踩的坑

1. **只看状态码** → 把空 200 当绕过。必须同时看 `content-length` 与 `content-type`。
2. **没有应用层基线** → 无法证明「分叉」。先找一条正常 Host 下明确 401 或明确大 body 的路径。
3. **走了代理** → 响应头被改写或返回代理页，看不到 `server: Caddy`。必须 `--noproxy '*'`。
4. **把源站 :3000 的 401 当「绕过失败」** → 那恰好证明现象只在 Caddy 层，是本条的关键对照。
5. **用 `HEAD` 或静态资源判** → `content-length: 0` 可能本来就是正常响应。必须用有业务语义的 API 路径。

## 八、证伪条件

- ① 空 200 的 body 中含 JSON / HTML / 任何数据 ⇒ 不是本条，需按真实响应重新评估；
- ② 该 200 能取回 `/api/settings` 的配置，或能触发 `/api/orders/retry` 的状态变化 ⇒ 不是本条，应升级；
- ③ `Host: <真实域名>` 的行为也异常（非 401/非 10626B）⇒ 先排除基线本身的问题，再下结论；
- ④ 换 Host 返回 421/404/403 而非 200 ⇒ 该反代已加 catch-all 拒绝，本条不成立（属正常加固）。

## 九、通用化建议

本判据适用于任何 **Caddy / nginx / Traefik 默认站点未配置 catch-all** 的场景：
- 见到「任意非本站 Host → 200 且 body 极短（0 或固定默认页）」时，先记 **假阳性**，不要记漏洞；
- 真正的 Host 头绕过应表现为：**body 与正常 Host 不同且含真实数据**，或**状态码/业务态发生可观测变化**；
- 在报告里写「Host 伪造」类发现时，必须附 `正常 Host 基线 / 伪造 Host 响应 / 源站直连对照` 三段证据，缺一不可。