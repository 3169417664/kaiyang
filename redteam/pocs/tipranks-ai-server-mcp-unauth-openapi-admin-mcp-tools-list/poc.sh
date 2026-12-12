## 原始验证记录（2026-11-09 17:25–17:36 UTC，平台工作机 curl 直连 + 前端 bundle 逆向 tr-cdn main.min.js）

### 入口发现
www.tipranks.com 前端 bundle 指到两个独立后端子域（均不带 Cloudflare）：
- https://ai-server.tipranks.com  (FastAPI "AI Portfolio Analysis" 2.0.0)
- https://mcp.tipranks.com        (MCP streamable-http)

### 证据 1 —— FastAPI 文档未鉴权
$ curl -s -o /dev/null -w '%{http_code} %{size_download}\n' https://ai-server.tipranks.com/openapi.json
200 72635

$ curl -s https://ai-server.tipranks.com/openapi.json | python3 -c "import sys,json;d=json.load(sys.stdin);print(d['info']['title'],len(d['paths']),'paths')"
AI Portfolio Analysis 84 paths

/ docs 与 /redoc 同为 200。84 条路径 + 19 个数据模型，含完整 /api/admin/* 管理面：
- /api/admin/login
- /api/admin/users/{user_id}/password
- /api/admin/tenants/{tenant_id}/service-token/rotate   （以及 revoke）
- 用户创建/启停用、租户创建、日志、用量、B2B prompt 编辑、合规配置等
模型 schema 泄露：
- AdminCreateUserRequest { email, password, tenant_id, role }
- WidgetSessionRequest { external_user_id, email, tier, ... }

### 证据 2 —— 业务接口仍有鉴权（因此判为信息泄露而非越权）
$ curl -s -o /dev/null -w '%{http_code}\n' https://ai-server.tipranks.com/api/admin/users
401
# body: {"detail":"Admin authentication required"}

### 证据 3 —— MCP tools/list 未鉴权
$ curl -s -X POST https://mcp.tipranks.com/mcp \
  -H 'Content-Type: application/json' \
  -H 'Accept: application/json, text/event-stream' \
  -d '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}' | head -c 120
event: message
data: {"jsonrpc":"2.0","id":2,"result":{"tools":[{"...
# 共 71 个后端工具；其中 portfolio 读取类工具需要用户 OAuth 授权；
# tools/call 执行层要求 tr_live_ API key，故执行未遂，仅清单泄露。

### 影响与边界（如实）
- 属于信息泄露/暴露面测绘：拿到精确的内部管理接口路径、参数结构、角色与租户字段、以及 MCP 工具清单。
- 未获取任何数据：admin 面 401、tools/call 需 API key。
- 真实价值：显著降低后续凭据/令牌验证成本（知道登录接口字段、角色枚举、service-token 轮换端点、工具入参）。
- 修复建议：后端子域纳入 WAF/统一网关；生产环境关闭 FastAPI docs（docs_url=None, redoc_url=None, openapi_url=None）；MCP initialize/tools/list 也需鉴权。