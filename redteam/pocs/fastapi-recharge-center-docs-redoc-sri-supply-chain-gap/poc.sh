#!/usr/bin/env bash
# API 文档页 /docs、/redoc 供应链信任缺口判定（外链 CDN 脚本无 SRI + 浮动版本 + 无 CSP）
# 靶标示例: https://192.252.182.25 （FastAPI 充值中心 API，2026-11-04 实测，task#21 / work#3314）
# 适用面: /docs、/redoc 形态（FastAPI/OpenAPI 默认文档路由），页面资源引自公网 CDN
# 关联: 同靶「文档未授权暴露 API 全清单」见 id=587 (fastapi-recharge-center-openapi-docs-unauth-api-surface)；
#       通用投毒判定法（同源资源/资源域写/CORS/缓存口径）见 id=301；本条只补「第三方 CDN 依赖信任面」维度

T=https://192.252.182.25   # 换目标只改这里；自签证书加 -k；经平台代理直连源站时加 --noproxy '*'
UA="<浏览器UA>"

# ── ① 文档页匿名可读 + 外链脚本无 SRI ─────────────────────────────────────
# 判据: 匿名 200；正文引用 cdn.jsdelivr.net 的 swagger-ui-dist@5 / redoc@2；
#       integrity= 与 crossorigin 计数均为 0；版本为浮动范围（@5/@2）而非固定版本
curl -sk -A "$UA" "$T/docs"  -o docs443.html  -w 'docs : %{http_code} %{size_download}B\n'
curl -sk -A "$UA" "$T/redoc" -o redoc443.html -w 'redoc: %{http_code} %{size_download}B\n'
grep -oE '(src|href)="https://cdn\.jsdelivr[^"]*"' docs443.html redoc443.html
# 本靶实测:
#   docs443.html  → https://cdn.jsdelivr.net/npm/swagger-ui-dist@5/swagger-ui.css
#                   https://cdn.jsdelivr.net/npm/swagger-ui-dist@5/swagger-ui-bundle.js
#   redoc443.html → https://cdn.jsdelivr.net/npm/redoc@2/bundles/redoc.standalone.js
#                   （另有 Google Fonts css 外链，同样无 SRI）
grep -ci 'integrity='   docs443.html redoc443.html   # 期望 0 / 0
grep -ci 'crossorigin'  docs443.html redoc443.html   # 期望 0 / 0

# ── ② 响应加固缺失：无 CSP ───────────────────────────────────────────────
curl -skI "$T/docs" | grep -i 'content-security-policy'   # 期望无输出 → 投毒脚本可在页面执行
# 本靶响应头仅 Cache-Control / Connection / Content-Length / Content-Type / Date / Server

# ── ③ 定级差分：明文通道是否存在文档页（决定有无被动 MITM 直替链）─────────
curl -s -A "$UA" -H 'Host: <业务域名>' http://<源站IP>/docs -o p80_docs.html -w '%{http_code}\n'
grep -oE '(src|href)="http://[^"]*"' docs443.html redoc443.html   # 期望无输出（资源全部 https）
# 本靶实测: 明文 80 用业务域名与裸 IP 共 6 次 Host 差分均 → 404 / 548B nginx 停靠页，
# grep -l jsdelivr p80_*.html → NONE
# ⇒ 不存在"明文页 + 缺 SRI"的被动 MITM 直替链，风险止于供应链信任缺口，评 low。

# ── ④ 同源影响延伸（判影响面，无需额外请求）──────────────────────────────
# /docs 与业务首页同源，业务页从 location.search 取唯一鉴权因子：
#   const token = new URLSearchParams(location.search).get('t');   // 入口形如 /?t=<token>、/docs?t=<token>
# ⇒ CDN 投毒脚本一旦在文档页执行，即处于 API 同源上下文，可读 location.search 窃取 t。

# ── 失败时的常见原因 ─────────────────────────────────────────────────────
# - /docs、/redoc 返回 404: 生产关闭了文档路由（docs_url/redoc_url=None），本条不适用，
#   改试 /api/openapi.json、/v3/api-docs、/swagger-ui.html
# - 返回 401/403: 文档路由被网关鉴权，先按 id=587 的 openapi.json 路子确认面是否存在
# - 资源是本地静态(/static/...)而非第三方 CDN: 无供应链面，只剩"文档匿名可读"（走 id=587）
# - 存在 integrity=/crossorigin= 或 CSP: 供应链面被堵，仅剩文档匿名可读
# - 明文 80 也有文档页且存在 http:// 资源引用: 升级为中/高危（被动 MITM 可直替脚本），另立条目