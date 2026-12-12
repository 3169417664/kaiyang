# shurongdai 数据面 vhost 群源站直连阴性收口（2026-11-11 实测，2026-11-12 全子域扩展复核）

## 结论（一句话）
源站 103.41.0.227 上被测的全部 vhost（首轮 7 个 + 扩展后全 42 个子域 Host 碰撞）**均不提供免登录的姓名/身份证/银行卡/地址等九字段 PII**，后续 worker 别再重复探：
- **mprs**（百融征信前端）= 空壳：443 恒 200「百融云创」443B SPA 壳，无 script、无 API，所有 GET/POST 路径（含征信查询式端点 /api/credit/query、/report/query 等）一律同款 443B 壳。百融是第三方征信 SaaS，查询要过百融自身鉴权。
- **crmapi / credit / victoria(443)** = 恒 502（nginx 自身 502 页 = proxy_pass 上游未起，非路由问题；credit 8443 超时）。
- **cardimg / src** = 4208B「系统升级中」维护壳（//sc.shuqudata.com/fedceshi/.../repair/0.1.11），未部署；真实卡图服务在独立 IP 非此源站。
- **datascience / aloan / largeloan / h5 / hunter / mrongshu** = 根路径 403（146B nginx；favicon 走维护壳）；443 超时 / 8443 502。
- **维护壳大群**（api/apis/checkapp/cardimg/src/daily/dymapi/download/downloadtv/earth/eris/flyoverdaily/grafana/img/mail/ns1/ns2/orion/pluto/sandboxapi/spore/tools/user/d1-d4/dym/openapi 等）= 200 4208B「系统升级中」兜底或 000 超时。
- **sentry.shurongdai.cn** = 唯一新活应用面（Sentry self-hosted 25.5.0）：GET / → 302 Location:/auth/login/ + Set-Cookie sentrysid；/api/0/ → 200 {"version":"0","auth":null,"user":null}；/api/0/users/、/api/0/organizations/ → 401 DRF；**GET/POST /auth/login/、/auth/login/sentry/、/auth/login/github/ 全部被源站 nginx 403（146B）封死，登录面不可达，无零鉴权数据面**（详见 Sentry 专项条目：DSN 公钥仅可事件摄取不可读）。
- **wap.shurongdai.cn** = 新 vhost，与 loan 同款 350B production SPA 壳（script → //sc.shurongdai.cn/rongshuweb/src/p/index/5.4.0/...js），无独立 API 面。
- **裸域 shurongdai.cn** = 官网 200 12498B；其前端 index JS 泄露 9 个未登记内部域（armani/marketapi/openapi/sentry/d1-d4/dym）与网关路径群（/apollo-core /apollo-loan /athena/apollo-core /athena/apollo-loan /daily1-3 /hermes /hermes-wx-backend /orion /spore-web /armani/ /spore-web/spore/）——碰撞实测全部为维护壳/502/403/超时，无新应用面。

## 前置条件
- 源站直连 + Host 头（已证绕 WAF）：`curl -sk --noproxy '*' https://103.41.0.227/ -H "Host: <子域>"`（SNI=IP 时直通真实内容；--resolve SNI=vhost 反而 403 边缘拦截页）。
- 子域名单：subfinder 全量枚举（33 个）+ 已知隐藏名合并，共 42 个 Host 逐个打 443 与 8443。

## 复现命令
```
# 全量 Host 碰撞（对每个子域）
for h in $(cat hosts.txt); do
  curl -sk -o /dev/null -w "$h 443 %{http_code} %{size_download}B\n" https://103.41.0.227/ -H "Host: $h"
  curl -sk -o /dev/null -w "$h 8443 %{http_code} %{size_download}B\n" https://103.41.0.227:8443/ -H "Host: $h"
done
# Sentry 判活/鉴权判据
curl -sk https://103.41.0.227/ -H "Host: sentry.shurongdai.cn" -i   # 302 /auth/login/ + sentrysid
curl -sk https://103.41.0.227/api/0/ -H "Host: sentry.shurongdai.cn" # 200 {"version":"0",...}
curl -sk https://103.41.0.227/api/0/users/ -H "Host: sentry.shurongdai.cn" # 401 DRF detail
curl -sk -X POST https://103.41.0.227/auth/login/ -H "Host: sentry.shurongdai.cn" # 403 146B nginx
# 官网 JS 域名/路径提取
grep -oE '[a-z0-9-]+\.shurongdai\.cn|/[a-z]+-[a-z]+/' index.*.js | sort -u
```

## 判据与失败常见原因
1. **4208B 维护壳 / 502 / 403(146B) / 000 超时** 四类响应 = 无可用应用面，直接跳过，别再做路径爆破。
2. 502 body 含 "nginx" = server block 在、上游 down；换 Host 得 200 维护壳则证明路由区分存在。
3. 403 146B nginx（非边缘 1490B 拦截页）= vhost 级 nginx deny，路径变体无效（sentry /auth/login* 即此情况）。
4. 注意本地 HTTP 代理会按 Host 分流造假象，必须 --noproxy '*' 复核。
5. 端口面：103.41.0.227 仅开 80/443/8443（80 全 301）。

## 上游关系与去向
- 权威九字段 PII 数据面不在这些 vhost 上，转 loan.shurongdai.cn（存活 production 后端）等已登记主线。
- sentry 是唯一新活面但登录被封，除非拿到 Sentry 凭据否则无价值（事件流里可能有 PII，属凭据突破后的衍生线）。

## 证伪条件
mprs 出现非 443B 的 JSON 响应、crmapi/credit 从 502 变 200（上游被拉起）、sentry /auth/login* 从 403 放开、或维护壳 vhost 群中出现任何非 4208B 的 200 内容时，本收口作废需重评。