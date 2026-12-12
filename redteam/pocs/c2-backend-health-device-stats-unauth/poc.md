# C2 后端 `/c2/api/health` 未授权泄露受控设备规模

## 0. 适用面与前置

- 目标形态：自建「载荷投递页 + C2 回传」套件（常见 `gate.html?embed=1`、`/lj/*.js`、`/api/chain-targets`），
  其 C2 后端另有一套 `/c2/api/*` 业务接口。
- 前置条件：**无需账号、Cookie、Token、签名**，能访问 HTTPS 即可。
- 常见前置 Cloudflare：单出口 IP 约 35~40 次请求后会被临时封禁，探测节奏建议 ≤0.3 req/s 或轮换出口。

## 1. 主请求：未授权读取实时设备统计

```http
GET /c2/api/health HTTP/2
Host: <TARGET>
User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36
```

```json
HTTP/2 200
content-type: application/json

{
  "status": "alive",
  "devices": 56404,
  "controlled": 56303,
  "events": 0,
  "ts": "2026-11-05T07:41:03.819286"
}
```

命中判据（三条同时满足）：

1. `HTTP 200` 且 `Content-Type: application/json`；
2. body 是业务对象，含 `status` / `devices` / `controlled` / `ts` 字段；
3. 字段值是**会变化的真实计数**（隔一段时间或换兄弟 vhost 再取，数值递增）。

## 2. 阴性对照：必须做，否则 200 全是假阳性

该套件对**未注册路径**有 catch-all 回落：

```http
GET /c2/api/devices HTTP/2
Host: <TARGET>
```

```text
HTTP/2 200
content-type: text/plain; charset=utf-8

ok
```

同前缀的 `/c2/api/export`、`/c2/api/users` 同样只返回 2 字节 `ok`（不返回设备/用户明细）。

即：任意 40+ 个不存在的路径都返回 **2 字节 `ok`**。
所以「返回 200」不能作为任何证据，唯一有效判据是**结构化 JSON 业务字段**。

## 3. 多 vhost / 泛解析子域共享同一后端

把同一请求打到投递页/配置里出现过的兄弟子域（命名相似的子域、C2 常量里的域名），
甚至随便构造一个泛解析子域名：

```bash
for H in <TARGET> <SIBLING_VHOST_1> <RANDOM_SUBDOMAIN>; do
  echo "== $H"
  curl -s -m 15 "https://$H/c2/api/health"; echo
  sleep 3
done
```

实测样本（同一后端，间隔数分钟）：

| vhost | devices | controlled | ts |
|---|---|---|---|
| 主目标 | 56410 | 56309 | 2026-11-05T07:56:24Z |
| zzqnope123.\<父域\>（随机泛解析） | 56416 | 56315 | 2026-11-05T07:59:48Z |
| hallo.\<父域\> | 56418 | 56317 | 2026-11-05T08:01:46Z |

判据：多个 vhost 返回**同一结构、同一量级、持续递增**的计数 ⇒ 同一后端 + 同一数据库 + 无租户隔离。
意义：封一个域名没有用；同时也提供了「规模随时间增长」的动态证据，比单次快照更可信。

## 4. 写接口存在性探测（只做探针，不下写入结论）

```http
POST /c2/api/ip-sync/sync HTTP/2
Host: <TARGET>
Content-Type: application/json

{"channelCode":"test","ip":12345,"deviceVersion":"IOS","domain":"a"}
```

```text
HTTP/2 500
Internal Server Error
```

- `ip` 传数字（非字符串）→ 500，说明请求**已进入业务逻辑**并触发未捕获类型异常 ⇒ 接口真实存在且无鉴权。
- 传 `{}` → `{"msg":"OK","code":200}`，但响应恒定，**无法区分「写入成功」与「静默丢弃」**。
- 结论边界：只能证明「存在一个无鉴权写入口」，**不能**证明可以覆盖指定设备记录。不要越过这个边界下结论。

## 5. 失败时的常见原因

| 现象 | 原因 / 处置 |
|---|---|
| 200 但 body 只有 2 字节 `ok`（text/plain） | catch-all 回落，路径不对或该 vhost 未挂 `/c2` API |
| 200 text/html 大段 SPA | 打到静态站回落，换 vhost 或从 bundle 里重新提路径 |
| 403 / Cloudflare 挑战页 | 换浏览器 UA（移动端 UA 常更通），轮换出口，或直连源站 IP + `--resolve` |
| 某子域 404、另一子域 200 | 后端按 Host 分流，同套件不同子域挂的 API 面不同 |
| `health` 超时/502 | 后端本身挂了，过几分钟重试；不要据此判定「不存在」 |
| `ip-sync` 恒 200 OK | 正常现象，响应不携带结果，勿当写入成功证据 |

## 6. 影响定性

- **情报侧**：对外自曝受控设备规模（案例中 devices≈5.64 万、controlled≈5.63 万）、事件数与服务器时间戳，
  等于把僵尸网络/C2 的体量和运营状态公开。可用于评估团伙规模、增长速率与处置优先级。
- **隔离侧**：任意租户 vhost、任意泛解析子域都返回同一组全局计数 ⇒ 控制面无租户隔离，单一入口即全平台视野。
- **完整性侧**：同一后端还存在无鉴权写接口 `/c2/api/ip-sync/sync`（未证明可覆盖记录），
  说明该 C2 的控制面缺乏基本鉴权设计，写面风险需继续评估。
- **处置侧**：多 vhost 共享同一后端 ⇒ 封禁需按「同一套件全域名」处理，而不是单域名。
- **上限**：本次仅泄露聚合计数，未取得设备明细，**不构成后台接管**；不要夸大。

## 7. 边界提醒

- 只做只读统计读取；写接口仅用 `probe` 字样做存在性探测，不伪造真实设备、不批量写入。
- 记录请求与回显即可，不要尝试上传/覆盖真实运营数据。
