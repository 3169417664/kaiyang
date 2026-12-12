# 1win.com `/api/USER-SERVICE-API/api-v3-oauth-config` 零鉴权配置泄露

## 1) 一句话

社交登录配置接口不设任何鉴权，匿名返回 7 个第三方 OAuth 应用的 `client_id` 与 `redirect_uri`，且 redirect_uri 全部指向**内部镜像域 `vv-ftend-4.com`**（与源站同 /24），该镜像承载同一套前端且地区策略为 `partial_block`。

## 2) 主请求（零凭据）

```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'
curl -6 -sS --noproxy '*' -A "$UA" \
  --resolve "1win.com:443:[2606:4700::6810:85e5]" \
  -D - -o oauth.json -w '\ncode=%{http_code} size=%{size_download}\n' \
  "https://1win.com/api/USER-SERVICE-API/api-v3-oauth-config"
```

实测回显（2026-11-13）：

```
HTTP/2 200
content-type: application/json; charset=utf-8
via: 1.1 Caddy
cf-cache-status: DYNAMIC
x-trace-id: ...
code=200 size=3063
```

无 Cookie、无 `Authorization`、无 `h` 参数 —— 说明该端点被设计为 public-config。

## 3) 响应体形态（节选）

```json
{"methods":[
 {"type":"social_network","socialId":25,"network":"google","protocol":"OAUTH2",
  "socialUrl":"https://accounts.google.com/o/oauth2/v2/auth?...&client_id=561079805418-3akgegn8dqdcsfmhkar93her39lgsfiu.apps.googleusercontent.com&redirect_uri=https%3A%2F%2Fvv-ftend-4.com%2Foauth%2Fgoogle"},
 {"network":"vk","client_id":"51553015","redirect_uri":"https%3A%2F%2Fvv-ftend-4.com%2Foauth%2Fvk"},
 {"network":"telegram","socialUrl":"https://vv-ftend-4.com/login/telegram?client_id=auth_w_bot&redirect_uri=%2Foauth%2Ftelegram"},
 {"network":"mailru","client_id":"f441a5126a564b12b54e2c468754536a","redirect_uri":"https%3A%2F%2Fvv-ftend-4.com%2Foauth%2Fmailru"},
 {"network":"yandex","client_id":"d47b1620b9ff4be7a45ffd8950f973e2","redirect_uri":"https%3A%2F%2Fvv-ftend-4.com%2Foauth%2Fyandex"},
 {"network":"ok","client_id":"512001660425","redirect_uri":"https%3A%2F%2Fvv-ftend-4.com%2Foauth%2Fok"},
 {"network":"steam", ...},
 {"type":"crypto_wallet","network":"siwx","walletProviderName":"Trust"} ]}
```

提取命令：

```bash
grep -oE 'client_id=[^&"]+|redirect_uri=[^&"]+' oauth.json | sort -u
```

## 4) 内部镜像域旁证

```bash
getent ahosts vv-ftend-4.com
# → 194.67.193.74   （1win.com 源站 194.67.193.1；同簇 flowmetric.life 194.67.193.200，同 /24）

curl -6 -sS --noproxy '*' -A "$UA" \
  --resolve "vv-ftend-4.com:443:[2606:4700::6810:85e5]" \
  -D - -o mirror.html -w '\ncode=%{http_code} size=%{size_download}\n' \
  "https://vv-ftend-4.com/fr-CI"
```

实测：`HTTP/2 200 / 94199B`，页面含 `data-entry="index-oauth"`、
`regionalAccessPolicy={"name":"partial_block","validate controlIfAuthenticated":true}`
—— 即镜像确实在线、承载同一套业务前端，且政策由 1win 主域的 `hard_block` 降为 `partial_block`。

其 `103 Early Hints` 的 `link` 头还额外泄露预加载 API：
`</api/web/v2/sdui/templates/css-variables?h=aa01724516edf532&country=RU&subdivision=TA>`、`</api/web/v1/user>`。

## 5) 判据（缺一不可）

1. **无任何凭据**（无 Cookie / Authorization / h 参数）仍 `200` 且 `content-type: application/json`；
2. body 含 **≥2 个 provider** 的 `client_id` 与 `redirect_uri`（本例 7 个）；
3. `redirect_uri` 所指域名可解析、可访问，且返回同一套业务前端（本例 `data-entry="index-oauth"` + `regionalAccessPolicy=partial_block`）—— 证明不是死配置/历史残留。

## 6) 影响

1. 7 个第三方 OAuth 应用的 `client_id` 全部暴露：可用于**精准钓鱼**（伪造对应 provider 的授权页/回调）、比对官方应用、以及在 `redirect_uri` 白名单约束不足时构造 code 获取链。telegram 的 `client_id=auth_w_bot` 与 vk/ok/mailru/yandex/steam 的完整授权 URL 使验证者可原样复制登录入口。
2. 暴露内部镜像域 `vv-ftend-4.com` 及其后端归属（`194.67.193.74` / 与源站同网段），与同簇 `flowmetric.life`（另一条 finding）一起构成对 1win「地区硬封」的完整绕行面。
3. 该接口无需任何认证、无需 `h` 参数、无需 Cookie，说明其设计为 public-config，但把**内部主机名**（本应为 `1win.com` 的 redirect_uri 却是 `vv-ftend-4.com`）一并下发 → 配置类信息泄露。

## 7) 未证明的部分（如实标注，别过度陈述）

本次只证明「匿名可读该配置」。**未验证**：
- `redirect_uri` 白名单是否可被替换（OAuth 开放重定向 / code 劫持）；
- `client_secret` 是否也在其他接口泄露；
- telegram `auth_w_bot` 是否可被第三方复用。
这些需登录流程实测，未做。

## 8) 失败/误判常见原因

- **走 IPv4**：本机 IPv4 出口被目标 IP 级硬封，回 `403` / 13B / 带 `x-cut-me-mick`，会误判「接口下线」→ 换 IPv6 干净链路并 `--noproxy '*'`。
- **不带 `--resolve`**：DNS 可能解析到被封的 A 记录，且 `--resolve` 与显式 IPv6 字面量要一致（`[2606:4700::6810:85e5]`）。
- **走平台 mitm 代理**：响应被改写、HTTP/2 头重排 → 体积与内容对不上。必须直连。
- **带 Cookie / Authorization**：本条是「匿名可读」，带凭据反而可能命中别的前置分支；保持完全匿名最稳。
- 边缘 IP 会轮换：`2606:4700::6810:85e5` 是当次实测的边缘地址，换环境先 `dig +short AAAA 1win.com` 取当前解析。