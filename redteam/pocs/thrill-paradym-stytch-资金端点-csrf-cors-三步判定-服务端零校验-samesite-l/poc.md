# thrill(paradym) Cookie 认证通道 CSRF/CORS 三步判定（2026-11-14 实测）

## 背景
#2791 证实该平台接受纯 Cookie 认证（Set-Cookie token=<RS256 JWT 30天>，无 Authorization 头也能 200 读钱包列表）。判定该通道是否构成可跨站携带的伪造通道。

## 三步判定法
1. **Set-Cookie 属性采集**：重登 POST /v2/auth/login 抓原始 Set-Cookie。
   实测：`token=<JWT>; Path=/; Domain=.thrill1111.com; Max-Age=2592000; Secure; HttpOnly; SameSite=Lax`
   → 显式 SameSite=Lax = 主流浏览器跨站 POST **不携带**（显式 Lax 无 Chrome 默认-Lax 的 2 分钟 unsafe 豁免）。
2. **CORS 预检对照矩阵**（OPTIONS × Origin 变体 + 实际 GET 对照）：
   - evil Origin（csrf-probe.example / null / 随机攻击者域）预检 → 204 **零** Access-Control-* 头（Fastly 边缘直接回，via: varnish）
   - 合法 Origin（thrill1111.com）预检 → 204 + ACAO=https://thrill1111.com + ACAC:true + allow-headers 白名单 + Vary: Origin（白名单式非反射）
   - 结论：CORS 无缺陷，跨站 JS 读响应不可行；对照合法 Origin 是排除「OPTIONS 恒空」伪影的关键步。
3. **服务端 CSRF 校验差分**：cookie-only（无 Authorization）+ evil/null/无 Origin 三变体 POST 资金写端点。
   实测：POST /transfer/v1/players/self/tips {"cryptoAmount":{"value":"1000000","decimals":6,"currency":"USDT"},"players":["<自己username>"]} 三变体全 201 CREATED（收款人=自己、零余额资金不动）。
   → 服务端不校验 Origin/Referer、无 CSRF token 机制（零防护），唯一缓解 = SameSite=Lax 单点。

## 判定结论
- CORS 缺陷：**阴性**
- CSRF 浏览器侧可驱动性：**阴性**（显式 Lax 阻断）
- CSRF 服务端防护：**缺失**（finding #379，low）
- 升级触发器：① 任何 *.thrill1111.com 同站子域 XSS/接管（SameSite 不拦同站，api.thrill1111.com 属同站）② Set-Cookie 改 SameSite=None ③ 老旧浏览器/无 SameSite 的嵌入式 WebView
- 资金端点全为 POST，Lax 允许的跨站 top-level GET 导航无写目标

## 配方
curl_cffi chrome131 trust_env=False，先 GET https://thrill1111.com/ 收 thrill-visitor-id 同会话，请求间隔≥3.3s；预检变体至少含 evil/null/合法三组 Origin；写差分用自有账号+自有收款人+最小额（1 USDT decimals 6）。