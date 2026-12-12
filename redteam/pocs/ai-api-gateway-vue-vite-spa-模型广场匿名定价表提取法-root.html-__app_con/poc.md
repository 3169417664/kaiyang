## AI API Gateway（Vue/Vite SPA）模型广场匿名定价表提取法

适用：AI API Gateway 类站点（gin 后端 + Vue3/Vite SPA + __APP_CONFIG__ 内嵌配置）。

### 步骤（零写请求，纯匿名 GET）
1. GET / → root.html 内嵌 `__APP_CONFIG__={...}` 全量配置：registration_enabled / email_verify_enabled / turnstile / model_plaza_require_auth / contact_info。该配置即运行时开关真相（比 /api/status 类指纹端点可靠——本实例预设 New API 端点全 404）。
2. root.html 引用的主 index chunk（assets/index-*.js，~200KB）内 grep：
   - axios base（`create({baseURL:"/api/v1"...})`）
   - `.get("/path")` / `.post("/path")` 全量调用字面量 → 差集出非 admin 候选
   - `__vite__mapDeps` chunk 映射表 → View 名（ModelPlazaView/RegisterView/...）→ 具体 chunk 文件名
3. 对目标 View chunk（如 assets/ModelPlazaView-*.js）grep `get("/model-plaza")` 等数据端点 → base+path 拼完整 URL 匿名 GET。
4. 判据：200 且响应含 groups[].models[].pricing / official_pricing / per_request_price。

### 本实例实测结果（api.pandatk.com，192.6.47.7）
- GET https://api.pandatk.com/api/v1/model-plaza 匿名 → 200/36691B，10 组 52 模型全表
- 每模型同时含零售价 pricing 与上游官方价 official_pricing → 运营加价倍率可精确量化（稳定国模族 5~20×，Gemini官方协议/官方逆控组 ×1.0）
- 附带内部注释泄露（「待定价模型：xxx（上游密钥可拉取…）」）
- 差集对照阴性：setup/status 404（无自建 root 面）、announcements/auth/me 401、settings/public 200 仅配置镜像

### 注意
- 注册面 POST /api/v1/auth/register 服务端真校验 Cloudflare Turnstile（三变体同文 400 TURNSTILE_VERIFICATION_FAILED），字段级绕过不存在。
- 明文非标端口（如 :8000）与本站 doc 子域可能被部分代理出口拒绝（407/502），先测直连 socket 再判目标不可达。