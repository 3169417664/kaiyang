# mm555 族 test/frf2 线在 region-cn 出口上的未认证路由枚举收口

## 前置条件
- CliProxy 网关：`http://<user>-region-cn-sid-<随机>-t-15:<pass>@us2.cliproxy.io:3010`，**每发换随机 sid**。
- 每次发探针前先取基线：`GET /` 必须 200/8364B 且 title 含「管理员登录」；拿到 403/11566B（geo 拦截页）或 403/5700B（CF Just a moment）即换 sid 重取基线，且该次不计数。
- 全部为未认证 GET，零凭据零字典；python3 + requests（trust_env=False）经 CliProxy。

## 请求清单与实测结果（两线一致）
1. **基线（阳性对照之一）**：`GET /` → 200 8364B，title「管理员登录」= 出口已过应用层 geo 白名单，后续 404 是应用响应而非拦截页。
2. **Mobile/api 前缀（全部证否）**：`/Mobile/System/Index`、`/Mobile/System/SysConfig`、`/Mobile/System/User`、`/Mobile/Member/Index`、`/Mobile/Home/Index`、`/api/System/Index`、`/api/System/SysConfig`、`/api/System/User`、`/api/Member/AjaxLogin`（补 POST 空体仍 404）、`/SysConfig` → 全部 HTTP/1.1 404，Content-Length: 0，无正文。
3. **真实存在的三条后台路由（仅差登录会话）**：`/System/Index`、`/System/SysConfig`、`/Agent/Index` → 全部 302，Location: `/Member/Login?ReturnUrl=<路径精确回填>`（与 xy8 同构）。
4. **调试面（test 线，全阴）**：`/swagger/v1/swagger.json`、`/swagger/index.html`、`/appsettings.json`、`/appsettings.Production.json`、`/web.config`、`/.git/HEAD`、`/Home/Throw` 全 404；`/Home/Error` → 302 到 /error.html（自定义静态页 200/1138B，title「出错啦」，仅引用 /default/images/error.png，无堆栈无源码路径 → 非 debug 构建）。
5. **构建指纹定音**：`GET /default/adminscript.min.js` → 200 60596B，md5 `f33c86b995986a3a0d7fdd1449aeb78e`，与已知管理端 60596 构建逐字节相同（cmp 与 i3219 落盘一致）；67430B 构建（md5 2a01ea6e…）不出现 → 无第三套构建、无新动作名可挖；包内 Mobile/api/System 硬编码 0 处。
6. **阳性对照（证明 404 非统一拦截伪造）**：`GET /Free/VCode`（带 Referer: /Member/Login）→ 200，Content-Type: image/Jpeg，魔数 FFD8FFE0（test 线 1608B / frf2 线 1750B）。同 session 下应用路由层活着。

## 判据
- 404 响应头仅 Date / Content-Length: 0 / Server: cloudflare（无 nginx 版本、无 X-Powered-By）。
- 只有「新发现的 200 有正文接口」才构成漏洞面；本枚举全部落空 → 阴性收口。
- 302 的 ReturnUrl 逐字回填被探路径 = 路由存在、仅差认证；404 空 0B = 命名空间不存在。

## 失败时的常见原因
- 基线拿到 403/11566B：出口被 geo 拦截，404 结论无效（US/HK 出口下曾据此得出过伪 404 结论，region-cn 重做后才作数）；换 sid 重取基线。
- 403/5700B：Cloudflare Just a moment，换 sid。
- Mobile/api 前缀务必在管理线 vhost 上打（本枚举即证明其不存在）；若在会员线域名上另当别论。

## 产物
/opt/artex/data/tasks/23/i3237/：probe.jsonl(101行) + results_172328.json + 每条响应体 + error_html_full.bin