## 一句话
白标客服网关产品 = inchat 客服系统（前端 v3.18），前端 layui+jQuery+socket.io 客户端，后端 Java/Spring(JSESSIONID) + netty-socketio（engine.io v3）。

## 判别步骤（全部只读，零凭据）
1) `GET /tokens/error`
   - 200 `{"status":"AUTH_ERROR","data":null}`（35B）+ `Set-Cookie: JSESSIONID=` → 新构建；
   - 404/3B → 同产品旧构建（如 jspace.kcseo6mbcm.com）。
2) `GET /socket.io/?EIO=3&transport=polling&b64=1`
   - 200 文本形如 `113:0{"sid":"<UUIDv4>","upgrades":["websocket"],"pingInterval":25000,"pingTimeout":60000}` → engine.io v3 + netty-socketio 默认心跳（Java 生态，**不是** Node socket.io）。
3) 游客前端（最强指纹，匿名 200）：
   `GET /client/chatMessage/tourists/im.html?appid=<appId>` → HTML 内引用
   `/client/chatMessage/tourists/im/inchat.js` 与 `main.js?v=3.18`（layui.css/layui.all.js/jquery.min.js/socket.io.js/fingerprint.js/photoswipe）。
4) 根路径 `GET /` 或 `/im/` → 301 到 `/client/chatMessage/<appId>`（租户键直接暴露，可代替 getAppId 接口取 appId）。

## 接口/命名空间
- 免鉴权白名单：`/client/chatMessage/tourists/{getAppId,getChatConfig,getSocketUrl,getPage,getAgents,...}`
- 坐席面：`/client/chatMessage/agent/**`（含 im.html/index.html）统一 302 → `/tokens/error`，过滤器读 JSESSIONID 会话态，Authorization/Cookie/query token 均无效
- socket 命名空间：`/im/open?appid=&token=`、`/im/user?appid=&token=`、`/im/agent`

## 公开漏洞面
cve_search(inchat)=0、cve_search(netty-socketio)=0；socket.io/engine.io 的 CVE 全为 Node.js 包（CVE-2023-32695/CVE-2024-38355/CVE-2023-31125/CVE-2022-41940 等），对本 Java netty-socketio 实现不适用。默认管理入口未发现；产品 v3.18 的游客前端已内置 escapeHtml 转义（前端 XSS 已被修补）。

## 注意
同一产品在不同部署的构建不一致（/tokens/error 200 vs 404），做版本相关判定时须按部署分别确认。