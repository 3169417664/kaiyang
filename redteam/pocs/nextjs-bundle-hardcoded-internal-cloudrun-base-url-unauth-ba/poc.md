# Next.js bundle 泄露内部 Cloud Run 后端基址 + 完整内部 API 拓扑

## 一、前置条件
- 前端站点与内部后端均公网可达。
- 零账号 / 零 Cookie / 零 Token。
- **curl 必须 `--noproxy '*'` 直连**（平台代理会改写响应并漏记流量 → 假阴性）。
- 本机需 `grep`/`python3` 用于批量提取。

## 二、复现步骤

### 步骤 1 — 拿前端静态资源清单
```bash
curl -sS -k --noproxy '*' -D - "https://app.dzap.io/trade" -o trade.html
```
```
HTTP/2 200
（275753 bytes，页面引用 54 个 /_next/static/chunks/*.js）
```

### 步骤 2 — 在 chunk 中定位内部基址与 API 拓扑
```bash
grep -oE '/_next/static/chunks/[A-Za-z0-9._-]+\.js' trade.html | sort -u > chunks.txt
mkdir -p js
while read -r p; do
  curl -sS -k --noproxy '*' "https://app.dzap.io$p" -o "js/$(basename "$p")"
done < chunks.txt

grep -rhoE 'https://[A-Za-z0-9._-]+\.run\.app' js/ | sort -u
grep -rnoE '(ask_stream|zap/confirm|zap/chain|/chat/[a-z-]+|/v1/[a-z/]+)' js/ | sort -u
```
命中常量（`f4cec864061fb8b1.js`）：
```js
apiEndpoints.ai = {
  base: "https://nlp-ai-439689868940.europe-north1.run.app",
  chat: { askAI: "/ask_stream", base: "/chat", model: "/chat/model",
          models: "/chat/models", changeModel: "/chat/change-model" },
  executeZap: "/zap/confirm",
  changeChain: "/zap/chain"
}
```
同段还硬编码了 `api.dzap.io/v1`（生产）、`staging.dzap.io`、`zap.dzap.io/v1` —— 一次 grep 拿到全量内部/预发拓扑。

另一个 chunk（`4a73d5dba7422500.js`）暴露 Next 层透传关系：
```js
fetch("/api/execute_zap", {method:"POST", headers:{"Content-Type":"application/json"},
  body: JSON.stringify({message: e, sessionId: t})})
fetch("/api/change_chain", {method:"POST", headers:{"Content-Type":"application/json"},
  body: JSON.stringify({message: e, sessionId: t})})
ResponseToAIService = { executeZap: "executeZap", changeChain: "changeChain" }
```

### 步骤 3 — 判活：内部后端根路径指纹
```bash
curl -sS -k --noproxy '*' -D - "https://nlp-ai-439689868940.europe-north1.run.app/"
```
```
HTTP/2 200
x-powered-by: Express
server: Google Frontend
x-cloud-trace-context: ...
set-cookie: GAESA=...

{"message":"Alohomora! 🔑","hint":"Only a true wizard understands the magic... 🧙‍♂️"}
```
→ 技术栈确认：Express on Google Cloud Run，**零鉴权**，且根路径刻意返回引诱性文案（提示该服务本身是"隐藏入口"）。

### 步骤 4 — 区分「端点存在但 schema 不对」与「端点不存在」
```bash
# 存在：业务级 400
curl -sS -k --noproxy '*' -X POST -H 'Content-Type: application/json' \
  --data '{"message":"hi","sessionId":"AAAA"}' \
  "https://nlp-ai-439689868940.europe-north1.run.app/ask_stream"
# → HTTP 400 {"error":"Invalid request format"}

# 不存在：Express 默认 404
for p in /zap/confirm /zap/chain /chat /chat/models /health; do
  curl -sS -k --noproxy '*' -o /dev/null -w "$p GET=%{http_code} " "https://nlp-ai-439689868940.europe-north1.run.app$p"
  curl -sS -k --noproxy '*' -o /dev/null -w "POST=%{http_code}\n" -X POST "https://nlp-ai-439689868940.europe-north1.run.app$p"
done
# → 全部 404，body 为 "Cannot GET/POST xxx"
```

### 步骤 5（边界）— Next 层透传路由的服务端逻辑
```bash
curl -sS -k --noproxy '*' -X POST -H 'Content-Type: application/json' \
  --data '{"message":"hi","sessionId":"AAAA"}' \
  "https://app.dzap.io/api/execute_zap"
# → HTTP 404  x-matched-path: /api/execute_zap
#   {"error":"No zap pending for session AAAA"}
```
成对对照（各 14/6 组，可作为同类 Next handler 的判定模板）：
| 输入 | 响应 |
|---|---|
| 无 body / `not-json` / form-urlencoded / text-plain | 500 `{"error":"Internal server error"}`（裸 `JSON.parse`，唯一错误分支） |
| `{}` / 仅 sessionId / message=123 / `{"a":1}` / `["hi"]` | 400 `{"error":"Missing or invalid 'message' in request body"}` |
| `{'message':'hi'}` | 404 `{"error":"No zap pending for session undefined"}` |
| `{'message':'hi','sessionId':'AAAA'}` | 404 `{"error":"No zap pending for session AAAA"}` |

`sessionId` 不校验类型，经 `String()` 强转后原样回显：
`12345`→`"12345"`、`{"$ne":null}`→`"[object Object]"`、`["a","b"]`→`"a,b"`、`null`→`"null"`、`true`→`"true"`。
`message` 承载 `' OR 1=1-- -` / `{{7*7}}` / `$(id);`id`;|id` / 5000 字符 / 换行 → 全 404 且回显不含 message 内容（无注入面）。
GET/PUT → 405（Allow 为空），仅 POST + `application/json`。

## 三、判据
1. bundle 中出现的 `*.run.app` 域名可被独立请求，且根路径返回 `x-powered-by: Express` / `server: Google Frontend` → **硬编码地址不是死链**。
2. 目标端点返回业务级 400（`Invalid request format`）而非框架级 404（`Cannot POST xxx`）→ **端点已注册，只是 schema 不匹配**。
3. `x-matched-path` 头可证明请求真的进了 Next 路由层，而不是被 CDN/边缘兜底。

## 四、复用要点
- **必须拉全部 chunk 再 grep**，只看 HTML 拿不到基址：
  `grep -rhoE 'https://[A-Za-z0-9._-]+\.run\.app[a-zA-Z0-9/_-]*'`
- 同时 grep 内部路径族：`ask_stream|zap/confirm|zap/chain|/chat/|graphql|/v1/`，以及 `fetch("/api/...")` 处的透传关系。
- 拿到基址先打根路径看指纹，再按 bundle 里的路径**逐方法**试（GET/POST），用 400 vs 404 分档。
- 若全部 404：说明服务端挂了路径前缀或被网关改写 —— **回 bundle 找真实调用点（fetch/axios 处的字符串拼接）**，不要靠猜路径。
- `*.run.app` 是 Cloud Run 默认域，同类泄露在 Vercel/Netlify 前端 + GCP 后端的架构里很常见，可直接进字典。

## 五、本项未闭环的边界（如实记录，勿当成已确认漏洞）
- 未能构造出 `/ask_stream` 的正确 schema，因此未驱动 `/zap/confirm` 完成实际 zap 执行。
- 未取得任何跨用户 `sessionId` 的 pending zap（`/api/execute_zap` 对任意 sessionId 恒 404）。
- 未观察到内部服务返回 `Access-Control-Allow-Origin`，跨域直接读取不成立。
- 结论只到「内部服务拓扑与后端地址非预期暴露」这一层，定级 medium。