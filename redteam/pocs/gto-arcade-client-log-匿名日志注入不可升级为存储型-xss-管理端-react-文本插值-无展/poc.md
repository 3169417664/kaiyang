# 日志注入 → 后台存储型 XSS 的否证流程（gtoarcade 实证）

## 结论
`POST /api/v1/wallet/goat/public-process/client-log` 的匿名写入**成立**，但升级为员工后台存储型 XSS **不成立**：
1. 读侧 `/api/v1/wallet/transactions/admin/payment-errors` 需 staff JWT，所有归一化变体与伪 token 均 401（验签真实）；
2. 管理端 SPA 中该数据**没有任何展示入口**（bundle 关键字 0 命中）；
3. 唯一相关页面用 React JSX children 文本插值，默认转义；全包 `v-html`=0，`dangerouslySetInnerHTML` 仅用于邮件模板。

因此该漏洞定级为**审计/对账数据完整性污染（medium 上限，实操 low）**，不得写成"可打后台会话"。

## 否证四步（可复用到任意同类端点）

### ① 写入面坐实
同族 positive 条目（gtoarcade-wallet-goat-client-log-unauth-write）的命令；判据 = 无凭据 200 + `logged:true`。
注意：写入成功 ≠ 有危害；下一步才是定级关键。

### ② 读侧鉴权
```bash
curl -sk --noproxy '*' -o /dev/null -w '%{http_code}\n' \
  'https://<TARGET>/api/v1/wallet/transactions/admin/payment-errors'
# 变体全测：/api/v1//wallet/... 、尾斜杠、/. 、?x=1 、经 staging 反代
# 伪 token 对照：
#   -H 'Authorization: Bearer null'      → 401 "jwt malformed"
#   -H 'Authorization: Bearer <自签HS256>' → 401 "invalid signature"
```
判据：全部 401/403 **且**自签 token 报 `invalid signature`（说明是密码学校验而非可绕过的中间件）→ 读侧强鉴权成立。
若出现 200 → 立刻转为真实存储型 XSS 候选，进入③并准备渲染证据。

### ③ 管理端 bundle 静态审计
```bash
curl -sk 'https://<ADMIN_HOST>/assets/index-<hash>.js' -o admin.js
wc -c admin.js
grep -c 'v-html' admin.js
grep -o 'dangerouslySetInnerHTML' admin.js | wc -l
grep -inE 'client-?log|clientLog|client_log|errorLog|clientErrors' admin.js | head
```
本次实测值：2,291,579 B；`v-html`=0；`dangerouslySetInnerHTML`=16（全部位于邮件模板/邮件预览）；关键字命中 0。
同时定位渲染组件：payment-errors 页使用 `{N.playerMessage}` / `{N.responseText}` / `{N.responseCode}` —— JSX children 自动转义。

判据（三者任一为否即不构成 XSS）：
- 该数据在管理端是否存在展示页（关键字是否出现在路由/组件中）；
- 渲染处是否使用 `v-html` / `dangerouslySetInnerHTML` / `innerHTML`；
- 若使用，是否为外部可控字段（区别于邮件模板等静态拼接场景）。

### ④ 常见误判与坑
- **只测到写侧 200 就上报 XSS**：最常见的过度定级，必须补②③。
- **把 401 当"可能绕过"**：`invalid signature` 是明确验签证据，不要再堆路径变体。
- **把邮件模板的 dangerouslySetInnerHTML 计入页面渲染**：要逐处看上下文与数据源。
- **忽略 staging 同后端**：`--resolve` 指向 staging 反代访问同路径仍 401，可排除"生产配置漏挂守卫"。
- **写入测试数据本身要无害**：用伪造 orderId/标记串，不写真实用户信息；本端点不调网关，无扣款风险。
