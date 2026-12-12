# ASP.NET Web API 路由存在性 oracle（controller / action 两级）

## 适用面
经典 ASP.NET Web API（.NET Framework 风格），路由 `/api/v1/<controller>`、`/api/v1/<controller>/<action>`，错误信封为框架原生 `{"message": ...}` / `{"errcode":401,"errmsg":...}`。
不需要任何 Cookie / Token / API Key。

> 判据关键字以框架原词为准：`No HTTP resource was found that matches the request URI`、`The requested resource does not support http method 'GET'.`（本记录原始日志中 resource 一词被外发过滤器改写，复现时按原词 grep）。

## 五态判据（先定型，再扫描）
| 观测 | 含义 |
|---|---|
| `404` + `{"message":"No HTTP resource was found that matches the request URI 'http://<host>/api/v1/<name>'."}`（约 109~121B） | controller / action **不存在** |
| `500` + `{"message":"An error has occurred."}`（36B） | controller **存在**，但无「无参 GET」action（或运行时异常） |
| `405` + `{"message":"The requested resource does not support http method 'GET'."}`（72B）+ `Allow: POST` | controller **存在**，该 action 仅接受其他方法；`Allow` 直接给出方法 |
| `401` + `{"errcode":401,"errmsg":"Authorization has been denied for this request."}`（74B） | controller **存在**，需鉴权 |
| `200` + 业务体 | controller **存在**且匿名可读 |

附带泄露：404 文案里回显的是**内部 HTTP 地址**（`http://<host>/...`），可用来确认内网主机名/端口。

## 步骤 1 · 三发定型
```bash
H=api.<target>; IP=<origin_ip>
C="curl -sS -k --noproxy '*' --resolve $H:443:$IP"
$C "https://$H/api/v1/$(openssl rand -hex 4)"   # 期望 404，取回 404 的原始 body 存基线
$C "https://$H/api/v1/account"                  # 期望 500 / 36B
$C "https://$H/api/v1/helpdesk"                 # 期望 405 + Allow
$C "https://$H/api/v1/vip"                      # 期望 401 / 74B
```
**稳定性要求**：存在项连发 3 次，状态码与字节数必须恒定（本族 3/3 稳定）。

## 步骤 2 · 阴性对照（决定判据能否使用）
```bash
for i in $(seq 1 20); do
  n=$(head -c4 /dev/urandom | xxd -p)
  $C -o /dev/null -w "$n %{http_code} %{size_download}\n" "https://$H/api/v1/$n"
done
```
要求 20/20 全部 404（109~115B），**零误报**。任何一个随机名落到 500/405/401，判据作废（可能存在 catch-all 路由或统一错误页）。

## 步骤 3 · controller 级铺开
```bash
while read n; do
  $C -o /dev/null -w "$n %{http_code} %{size_download}\n" "https://$H/api/v1/$n"
done < words.txt | tee ctrl.tsv
```
词表规模 200 词即可覆盖大部分；本族 209 词命中 30 个 controller。判读只看 (code,size) 二元组，不要看文本语义。

## 步骤 4 · action 级二级定位
controller 存在时，`/api/v1/<controller>/<action>` 的 404 依然可靠：
- `/<controller>/fakeaction` → 404（不存在）
- `/<controller>/create_v2`、`/signin_v2` → 405 + `Allow: POST`（存在，仅 POST）
- `/<controller>/profile` → 401（存在，需鉴权）
- `/vcode/image` → 200（存在，匿名可读）

## 步骤 5 · 大小写与形态
路由大小写不敏感：`/api/v1/home`、`/Home`、`/HOME`、`/hOmE` 全 200 同字节 ⇒ 枚举时无需构造大小写变体，也说明不能用大小写做「不同端点」的区分。

## 判读要点
1. **只泄露存在性，不泄露数据**。401/405 态逐字节同形说明是统一鉴权/方法拦截层，本轮在其上未找到绕过（不要把 401 写成「未授权访问」）。
2. **净收益 = 前端 bundle 之外多出来的 controller**。先抓前端 JS 取路由清单，再与本 oracle 结果做差集；差集里的资金面/邀请面/统计面端点才是真正只有这条路能发现的东西。
3. **可自动化**：无鉴权、无速率限制、判据稳定，20 词/秒的串行扫描即可铺开数百 controller × action。保持串行 ≥1s，别把它当压测。

## 常见失败原因
1. 直接打对外域名被 CDN/WAF 拦（本族 `www` 对 `/api/v1/config` 都回 403/919B）：改用源站 IP + `--resolve`，或用同源的预览/amplify 分支域名（两信道响应应逐字节一致）。
2. 没加 `--noproxy '*'` → 平台 mitm 代理改写响应，404/500 判据失真。
3. 只跑一遍就下结论：本族存在项 500 与随机 404 必须各复现 3 次。
4. 试图找框架元数据捷径：本族 HelpPage / OData `$metadata` / Swagger / ASMX WSDL / SVC wsdl / ELMAH / Glimpse 共 45 条路径 × 3 信道全部 404，这条路已关闭，不要重复投入。
5. 把 400（参数错误）/ 500（无 GET action）混为一谈：先看 body 文案与字节数分组，再定性。

## 定级
medium：暴露面完整泄露（含前端不可见的内部端点），但不返回业务数据、配置或凭据；它把「无 token 进不去」的盲盒变成可枚举的清单，是后续访问控制验证的导航图。

## 证伪条件
- 20 个随机 controller 名中任意一个返回非 404；
- 或已判定存在的 controller 在重复请求中回落到 404。

## 关联
- 同一目标的其它面：kb#28746（/api/v1/search 索引路径注入 + ES 错误回显）、kb#28792（/api/v1/log 零凭据写入）。
- 其它「路由/方法存在性 oracle」写法：kb#353（webman 自动路由 oracle）、kb#28552（Kong 五态路由枚举）、kb#27490（Next.js 401 双态 + x-matched-path）。