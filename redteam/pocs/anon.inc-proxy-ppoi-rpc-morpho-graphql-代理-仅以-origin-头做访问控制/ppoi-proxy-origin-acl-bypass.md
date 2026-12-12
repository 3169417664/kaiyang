# 场景

目标在 CDN 后暴露一个前端代理（`proxy.<域名>`），把浏览器的 JSON-RPC（PPOI）与 GraphQL（Morpho）转发给上游服务。
访问控制**只做 Origin 头精确匹配**，且允许列表里含站点自身的公开 origin —— 而 Origin 是任意 HTTP 客户端都能随便写的。

# 前置

- 无需账号 / Cookie / JWT / API key。
- 允许的 Origin 从公开页面域名即可得到（本例 `https://anon.inc`；403 响应的 `Access-Control-Allow-Origin` 也可能泄漏其它被允许的 origin）。
- 必须用 curl / python 等客户端自定义 Origin（浏览器环境受同源策略约束，不是攻击面）。

# 判据三步（缺一不能定性）

1. **负控**：不带 Origin → `403`，body 恰为 `origin not allowed`（19 字节），
   响应含应用侧安全头与 `Vary: Origin` → 拦在代理自身，不是 Cloudflare。
2. **正控**：`Origin: https://<允许的公开域名>` → `200`，回包含
   `Access-Control-Allow-Origin: <该值>` 与 `Access-Control-Allow-Credentials: true`。
3. **写通道定性**：调一个写方法（`ppoi_submit_transact_proof`）空 params →
   `200 {"code":-32602,"message":"Invalid params","data":[{"missingProperty":"chainType"},...]}`
   = 请求已穿过代理进入**上游 JSON-Schema 校验**，写权限被打开。
   对照：换一个未授权 origin → `{"code":-32001,"message":"write methods are not permitted for this origin"}`
   → 写权限是按 Origin 分级的，不是全站开放。

# 请求样例

```http
POST /v1/ppoi/rpc HTTP/1.1
Host: proxy.<域名>
Content-Type: application/json
Origin: https://<允许的origin>

{"jsonrpc":"2.0","id":3,"method":"ppoi_node_status","params":{}}
```

```http
POST /v1/ppoi/rpc HTTP/1.1
Host: proxy.<域名>
Content-Type: application/json
Origin: https://<允许的origin>

{"jsonrpc":"2.0","id":4,"method":"ppoi_submit_transact_proof","params":{}}
```

```http
POST /v1/morpho/graphql HTTP/1.1
Host: proxy.<域名>
Content-Type: application/json
Origin: https://<允许的origin>

{"query":"{ __schema { queryType { fields { name } } } }"}
```

读接口回的是真实节点状态（各链 txid index / merkleroot / listKeys），
GraphQL introspection 回 28 个 query 字段，`extensions` 里带
`complexity` 与 `maximumComplexity`（本例 1,000,000）。

# 影响与定级

- 匿名借用站点自己的 PPOI 代理 + 重试队列提交 proof，消耗上游/代理额度；可用 GraphQL 发起高复杂度查询。
- 上游 PPOI 节点（`ppoi.<上游域名>`）本身公开且做密码学校验 → 未改数据、未取密钥 → **medium**。

# 失败时常见原因

- 只试了前缀/端口变体（`https://<域名>.evil.example`、带端口）→ 403：允许列表是**精确字符串匹配**，
  别把「绕不过」当接口不存在。
- 把 403 当 Cloudflare 拦：看 body 是否恰为 `origin not allowed` 且带 `Vary: Origin`。
- 用浏览器 fetch 复现 → Origin 是真实站点，伪造不了；换 curl。
