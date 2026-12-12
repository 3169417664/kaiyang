# Aivora exchange-llm-trade OpenAPI 匿名可读（信息泄露 / 接口契约泄露）

> 结论：springdoc 文档面零凭据可读，泄露 32 条接口 + 全部 DTO；规范里没有任何安全方案，
> 身份只靠客户端自报 header `exchange-user` —— 这是后续打越权/资金面的地图。
> 2026-11-10 复测：文档路径已被边缘收紧为 404，同服务应用层仍匿名可达（历史暴露型）。

## 1. 目标形态

- 生产 AI 交易服务 `exchange-llm-trade`，Spring Boot + springdoc-openapi 3.1.0（OpenAPI 3.1.0）
- 服务前缀：`/partners/api/exchange-llm-trade`（nginx 反代 → 上游 Spring 应用）
- 边缘响应头 `Server: CW`；同一域名下 `ws.aivora.com` 为移动端边缘，上游同为 `api.aivora.com`
- 同域另有独立服务前缀 `/llmTrade`（任务执行器），与本文档服务**不是同一个 spring 应用**

## 2. 请求（零凭据）

```http
GET /partners/api/exchange-llm-trade/v3/api-docs HTTP/1.1
Host: api.aivora.com
User-Agent: curl/8.21.0
Accept: */*
```

无 Cookie / Token / Authorization / `exchange-user`。

curl 等价：

```bash
curl -sS -k --noproxy '*' -o docs.json -w '%{http_code} %{size_download}\n' \
  -x socks4a://72.194.42.156:4145 \
  'https://api.aivora.com/partners/api/exchange-llm-trade/v3/api-docs'
```

## 3. 判据（历史实测响应，2026-11-01 23:40:59 UTC，流量 id 1793576457-2638）

```http
HTTP/1.1 200
Content-Type: application/json
Content-Length: 38709
Server: CW

{"openapi":"3.1.0","info":{"title":"exchange-llm-trade API","description":"exchange-llm-trade-api interface","version":"1.0"},"servers":[{"url":"http://<源站域名>","description":"Generated server url"}],"paths":{...32 条...}}
```

三条同时成立即判定：

1. `200` + `application/json` + 长度 38709（历史值）；
2. `info.title == "exchange-llm-trade API"`，`paths` 计数 = 32；
3. `components.securitySchemes` 缺失 / 为空，无全局 `security` —— 契约层自证「无需认证」；
4. 身份模型：header `exchange-user`，`integer` / `int64`，`required: false`（可自报）。

## 4. 解析与泄露面

```bash
python - <<'PY'
import json
d = json.load(open('docs.json'))
print('paths:', len(d['paths']))
print('securitySchemes:', d.get('components', {}).get('securitySchemes'))
for p, v in d['paths'].items():
    print(','.join(m.upper() for m in v), p)
PY
```

导出的敏感条目（HANDLERS.tsv）：

| 接口 | 性质 |
|---|---|
| `/aiba/inner/signal/push` | 标注「内部调用 API」，交易信号推送；DTO `SignalPushParam` |
| `/aiba/inner/model/position` | 标注「内部调用 API」，模型持仓回写；DTO `ModelPositionParam` |
| `/aiTraderJobHandler` | AI 交易任务入口 |
| `/test/aiTraderJob` | 测试用任务触发（生产暴露） |
| `/positionPnlMonitor` | 持仓盈亏监控任务 |
| `/user/trade/modify/copyTrade` | 跟单写面 |
| DTO 全量 | `ModelConfigInfo` / `StrategyConfigInfo`（含 `promptTemplate`）等 |

> inner 接口 + 无 securitySchemes + `exchange-user` 自报 = 典型的「内部接口直接挂在公网」；
> 后续验证方向是这些 inner 接口是否只校验 header、是否可伪造他人 uid 推送信号 / 回写持仓。

## 5. 2026-11-10 现状复核（关键，别误判）

文档路径已被边缘收紧：

```http
GET /llmTrade/{swagger-ui/index.html, v3/api-docs, v3/api-docs/swagger-config, swagger-resources, actuator/health}
GET /partners/api/exchange-llm-trade/v3/api-docs
→ HTTP 404 / 548B / sha16 d465172175d35d49（<center><h1>404 Not Found</h1></center> ... nginx）
```

同出口正控（证明是路由收紧而不是断网 / 被墙）：

```http
GET /llmTrade/       → 200 / 31B / sha16 7ecbbfc33494aceb   body: llm-trade job executor running.
GET /llmTrade/error  → 500 / 55B / sha16 bca021f133d53e93   body: {"timestamp":...,"status":999,"error":"None"}
GET <某已知业务接口> → 200 / 36B / sha16 0e60339639f68064   body: code 10021
```

⇒ 结论：**历史匿名暴露成立**（接口清单已完整泄露）；当前文档面已关闭，应用层仍匿名可达。
本条价值 = 接口/契约情报 + 该服务族的探测点位；不是当前可直接读取文档的活跃入口。

## 6. 失败时的常见原因

1. **CDN 按客户端 IP 封**：直连 45.32.109.185 → `403 openresty` + `Forbid_code 020100`。必须换 socks4a 出口
   （实测 `72.194.42.156:4145` / `199.102.107.145:4145` 可用），逐发 ≥1.9s。
2. **本机 TUN / fake-IP / 全局代理**：curl 必须 `--noproxy '*'` 或显式 `-x socks4a://...`
   （socks4a 在代理端解析域名），否则拿到本地代理的假响应，极易误判 404/403。
3. **漏掉服务前缀**：`/llmTrade/v3/api-docs` 与 `/partners/api/exchange-llm-trade/v3/api-docs`
   是两个不同 spring 服务；一个 404 不代表另一个不存在。
4. **把边缘 404 当已修复**：必须用同出口的 `/llmTrade/`（200）、`/llmTrade/error`（500）做正控。

## 7. 复用清单（同类 Spring Boot / springdoc / springfox 目标）

```
<prefix>/v3/api-docs
<prefix>/v3/api-docs/swagger-config
<prefix>/swagger-ui/index.html
<prefix>/swagger-ui.html
<prefix>/swagger-resources
<prefix>/v2/api-docs          # springfox 老版本
<prefix>/actuator/health      # 顺带确认后端存活
```

判定顺序：先看 `components.securitySchemes` 是否为空 → 再看 `paths` 里
`inner|internal|job|test|monitor|admin` 命名的接口 → 这些通常是后续越权/未授权的入口。