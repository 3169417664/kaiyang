# 结论

发卡 SaaS 后台子域 `robot.<主域>`（HC Robot，`innopacks/restapi` v0.0.1(20260609)，Laravel + Sanctum）
的 Panel Restful API 面对公网**零凭据可达**，且该子域的 **DNS A 记录直指源站 IP（不经 Cloudflare）**，
所以此前所有走 CF 边缘的测试（限速/口令/路由测绘）都没覆盖到这一面的真实形态。

三条可复用结论：

1. `GET /api/panel` → 200 / 47B 纯文本，**版本横幅** `This is Panel Restful APIs for v0.0.1(20260609)`；
   响应头带 `access-control-allow-origin: *`、`x-ratelimit-limit: 60`、`x-ratelimit-remaining: 59`、`server: nginx`，**无 cf-ray / cf-cache-status**。
2. 该前缀下所有路由级错误统一为 **HTTP 422 + JSON 信封**（`{"success":false,"message":...,"data":null}`），
   且 `Unauthenticated.`（58B）与 `The route ... could not be found.`（88–97B）严格二分
   ⇒ 构成**精确的未鉴权路由存在性 oracle**：不受 SPA 兜底干扰，比 404/405 判据更干净。
3. 借此坐实 `POST /api/panel/login`（唯一会话入口）、`GET /api/panel/{dashboard,articles,pages}` 三条受保护路由真实存在；
   面板前端 bundle 另吐出 `/panel/file_manager/iframe?type=&multiple=` 组件路径（**未验证可达性，仅线索**）。

# 前置

- 零 Cookie / 零 Authorization / 零 Token / 零账号。
- 先用 `dig` 判定该子域是走 CF 还是直出源站：本例 A 记录直接指向源站 `203.91.78.114`，
  响应头无 `cf-ray`，`server: nginx`。
- 本机 TCP 直连源站 80/443 超时（`/dev/tcp` 亦不通），故**必须经可用出口代理**访问
  （本例 `http://127.0.0.1:21131`）；换环境若直连不通，先换出口而不是判"站点下线"。
- 固定桌面 UA（Chrome/131）+ `Accept: application/json`；串行、只读 GET。

# Step 1 — 先判"有没有绕过 CF"（决定这块面值不值得挖）

```bash
H=robot.<主域>
dig +short A "$H" @1.1.1.1
#   期望：直接回源站 IP（本例 203.91.78.114），而不是 104.x / 172.6x / 188.x 这类 CF anycast

curl -sk -m 30 -x http://<EGRESS_PROXY> -D - -o /dev/null "https://$H/api/panel" | grep -iE '^server:|^cf-'
#   期望：server: nginx，且**没有** cf-ray / cf-cache-status ⇒ 该子域未接入 CF，源站直出
```

判据：`dig` 结果为源站 IP + 响应头无 `cf-*` ⇒ 该域名绕过 CF，边缘侧的 WAF/Bot/速率策略全部不适用，
历史 CF 侧探测结论（限速口径、路由测绘）不能直接套用到这一面。

# Step 2 — API 根横幅 + CORS 通配 + 限速头（主判据之一）

```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
curl -sk -m 30 -x http://<EGRESS_PROXY> -H "User-Agent: $UA" -H 'Accept: application/json' \
  -D - "https://$H/api/panel"
```

实测：

```
HTTP/2 200
content-type: text/html; charset=utf-8
access-control-allow-origin: *
cache-control: no-cache, private
x-ratelimit-limit: 60
x-ratelimit-remaining: 59
content-length: 47
server: nginx

This is Panel Restful APIs for v0.0.1(20260609)
```

要点：

- 横幅直接给出**精确版本 + 构建日期**，可用于同族站点指纹关联与已知漏洞/源码比对；
- `access-control-allow-origin: *` ⇒ 任意网页可在浏览器侧跨源读取该 API 的响应（对未鉴权端点即数据面，
  对需鉴权端点则是把"是否存在/是否 401"这类 oracle 暴露给任意第三方页面）；
- `x-ratelimit-limit: 60` 说明前面有固定窗口限速层（60 次），后续任何枚举都要按这个额度规划。

# Step 3 — 422 路由存在性 oracle（本条最可复用的部分）

```bash
for p in dashboard articles pages login file_manager zzz_not_exist; do
  printf '%-14s ' "$p"
  curl -sk -m 30 -x http://<EGRESS_PROXY> -H "User-Agent: $UA" -H 'Accept: application/json' \
    -o /tmp/o.$$ -w '%{http_code} %{size_download}B ' "https://$H/api/panel/$p"
  head -c 120 /tmp/o.$$; echo
done
```

四态对照表（全部 HTTP 422，靠**文案 + 字节数**区分）：

| 路径 | 码 / 体积 | body | 语义 |
|---|---|---|---|
| `/api/panel` | 200 / 47B | `This is Panel Restful APIs for v0.0.1(20260609)` | API 根横幅 |
| `/api/panel/dashboard`<br>`/api/panel/articles`<br>`/api/panel/pages` | 422 / 58B | `{"success":false,"message":"Unauthenticated.","data":null}` | **路由存在，鉴权中间件生效** |
| `/api/panel/login`（GET） | 422 / 127B | `{"success":false,"message":"The GET method is not supported for route api\/panel\/login. Supported methods: POST.","data":null}` | **POST-only 路由存在** = 唯一会话入口 |
| `/api/panel/<任意不存在的词>` | 422 / 88~97B | `{"success":false,"message":"The route api\/panel\/<word> could not be found.","data":null}` | 路由不存在（负样本基线） |

（负样本约 60 词实测均一致：users / orders / cards / codes / products / settings / files / upload /
exchange / redeem / balance / file_manager / attachments 等 —— 这些在**路由层**就是 404 语义，
不要误判成"被鉴权挡住"。）

判读要点：

- **不是 404 也不是 405**，而是 Laravel 异常处理统一包成 422 —— 所以必须看 `message` 文案，
  不能只看 status code 或字节数（58B / 88~97B / 127B 三档，被压缩或换构建后会变）。
- 这三档文案就是 oracle 的全部判据：`Unauthenticated.` = 真路由 + 需登录；
  `Supported methods:` = 真路由但方法不对；`could not be found` = 不存在。

# Step 4 — 从面板前端 bundle 取真实组件路径（线索，未验证）

```bash
curl -sk -m 30 -x http://<EGRESS_PROXY> -H "User-Agent: $UA" \
  "https://$H/build/panel/js/app.js" -o app.js     # 200 / 55,147B
grep -o 'file_manager/iframe?[^"`]*' app.js
# 命中：${urls.panel_base}/file_manager/iframe?type=${r.type}&multiple=${r.multiple?"1":"0"}
```

同时可见 `urls.upload_images`、`urls.file_manager_title` 等前端自声明路由。

⚠️ 该 `file_manager/iframe` 路径**本轮未做可达性验证**，只登记为线索；不要当成已验证入口。

同源旁证（登录页，零凭据可读）：

```bash
curl -sk -m 30 -x http://<EGRESS_PROXY> -D - "https://$H/panel/login"
# 200 / 3306B，title「HC Robot 后台管理」，含 meta csrf-token 与 form POST /panel/login（email/password）
# set-cookie: XSRF-TOKEN、card_saas_robot_dev_session_panel
```

# 判据（三条同时成立）

1. `GET /api/panel` → 200 且正文含 `This is Panel Restful APIs for v<版本>(<构建日期>)`；
2. 响应头 `access-control-allow-origin: *`，且 `dig` 指向源站 IP + 无 `cf-ray` ⇒ 该面绕过 CF 直出；
3. 422 文案可稳定二分：`Unauthenticated.`（存在）/ `Supported methods:`（存在但方法错）/ `could not be found`（不存在）。

# 失败 / 误判的常见原因

| 现象 | 真实原因 |
|---|---|
| 全部连接超时 / TLS EOF | 本机到源站的 TCP 被判掉；换可用出口代理，别判"站点下线" |
| 把 `could not be found` 当成"被鉴权挡住" | 那是路由不存在；存在但需登录的文案是 `Unauthenticated.` |
| 把 422 当"请求格式错"直接忽略 | 该框架把 404/405 语义也包成 422，必须读 `message` |
| 拿到 200 的 HTML/大页面就当"接口存在" | 未做 `/api/panel` 47B 横幅基线，可能撞 SPA 兜底或 vhost 串台 |
| 走本机 mitm 代理串台 | 会看到别站页面（假阳性）或 TLS 中断（假阴性）；用 `-x` 只指向明确可用出口，并做字节级对照 |
| 版本横幅里没有构建日期 | 该实例版本更旧/更新，按实际字符串记，不要套模板 |

# 边界与不夸大

- **已证**：API 面零凭据可达、版本指纹外泄、CORS 通配、422 路由 oracle 可分、三条路由真实存在（dashboard/articles/pages）、`POST /api/panel/login` 存在。
- **未证（勿当成已验证）**：未取得任何 token / 会话 —— `POST /api/panel/login` **零投递**（口令类受红线约束）；
  dashboard/articles/pages 只回 `Unauthenticated.`，**未回吐任何业务 JSON**；
  `file_manager/iframe` 未访问；未做路径穿越、未读 `.env`、未读兑换码。
- 因此本条**不构成**"未鉴权数据接口 / 后台权限 / 发卡能力"，只是信息暴露与暴露面扩张。

# 同源关联（同一目标上的其它条目，别重复挖）

- **限速口径与四态路由测绘**：同 host，已由 kb#1256 记录 `X-RateLimit-60` 固定窗口、
  `Too Many Attempts.` 判据与 `/api/panel/*` 路由四态（经 CF 边缘实测）。
  本条新增的是**源站直出绕过 CF** + `access-control-allow-origin: *` + 精确字节数对照，
  路由结论与之吻合，**不要重复做同一批路由枚举**。
- **白盒阴性结论**：kb#1374 已逐条核对 `routes/panel-api.php`，除 `POST /login` 外全部 `auth:sanctum`，
  没有路由级漏挂 ⇒ 这条 API 面不存在"未授权业务路由"，别在这条线上继续耗。
- **同 host 匿名信息泄露**：kb#1207（`/api/home` 回显 webroot + `/api/settings` 的 `icp_number` 误填管理员邮箱）。
- **登录时间侧信道**：kb#1373（`/panel/cli-login` bcrypt 慢路径可枚举管理员邮箱）。