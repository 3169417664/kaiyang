# api 子域 /healthz 零鉴权泄露内部服务标识与路由数量

## 一句话
应用层 `/healthz` 健康检查未挂鉴权，匿名 GET 返回 `200 + application/json`，直接吐出内部服务名与路由条目数量；若该子域是单 A 记录直连源站（非 CDN），泄露的就是内部服务真实标识而非边缘配置。

## 前置条件
1. 目标子域公网可达，且 `/healthz` 为已注册的应用路由；
2. 零账号 / 零 Cookie / 零 Token / 零 Authorization；
3. **必须 `curl --noproxy '*'` 直连**：该子域常直接解析到源站 IP（本例 124.156.162.99，单 A 记录，香港节点），走本机或平台 mitm 代理会改写响应体 / 返回 000 / TLS EOF，是本类目标最常见的假阴性来源；
4. 桌面 Chrome UA（同族站常见按 UA 分流，curl 默认 UA 会命中 `200/16B {"success":true}` 伪成功桩）；
5. `curl 8.x`，串行、每请求间隔 ≥3s。

## 复现步骤

### 0) DNS / 边缘定性（判断泄露的是内部标识还是 CDN 桩）
```bash
getent ahostsv4 api.<root>          # 期望：单 A 记录、非 Cloudflare 段
```
配合响应头判据：无 `cf-ray`、`Server: nginx/1.18.0 (Ubuntu)` 这类源站 nginx 直出特征。

### 1) 主判据（一发定论）
```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'
curl -sk --noproxy '*' -m 20 -A "$UA" -D raw/healthz.hdr -o raw/healthz.body \
  -w 'HTTP=%{http_code} SIZE=%{size_download}\n' https://api.<root>/healthz
```
期望：
```
HTTP=200 SIZE=56
Content-Type: application/json
Server: nginx/1.18.0 (Ubuntu)

{"status":"ok","service":"upstream-proxy-hk","routes":3}
```
字段语义：`service` 是内部服务命名（本例 `upstream-proxy-hk` = 香港上游代理节点，直接暴露机房/线路归属）；`routes` 是该网关已注册的路由条数（可用于推算规模）。

### 2) 负控（必做，排除通配兜底 / 软 404 假阳性）
同域打一组未注册路径，**期望全部 404 且体积固定**（本例 564B，nginx 原生 404 页）：
```bash
for p in /api/version /docs /openapi.json /v1/models /v1/chat/completions /status /metrics /readyz /health /; do
  curl -sk --noproxy '*' -A "$UA" -o /dev/null -w "$p %{http_code} %{size_download}\n" "https://api.<root>$p"
done
```
若这些路径也返回 `200 + JSON`，说明是通配兜底或边缘改写，本条不成立。

### 3) 判据三件套（缺一不可）
1. `200 + application/json`，body 为结构化 JSON（不是 HTML 兜底页）；
2. body 中出现 `service` / `name` / `version` / `routes` 等内部标识字段；
3. 负控路径全部 404 且体积固定（证明 `/healthz` 是真实注册端点）。

## 影响与边界（如实）
- 纯信息面：暴露内部服务命名（可推断部署地/线路，如 `*-hk` = 香港节点）与路由规模；不能读业务数据、不能认证绕过。定 **low / info-expose**。
- 战术价值：该子域若直连源站，说明它绕开了 CDN，是后续源站直连、Host 头路由、横向摸网的落点；`service` 名还可用于同族站群指纹关联（同一命名体系可反查同批部署）。
- 不要把 `routes` 的数量当成「可访问的路由清单」——只泄露条数，不泄露路径。

## 失败时常见原因
1. **未加 `--noproxy '*'`**：走了记录代理 → 响应被改写 / 000 / TLS EOF（最常见，且会得出全阴性假结论）；
2. **打到 CDN/边缘而非源站**：同路径可能被边缘统一改写为 404/伪 200，先做步骤 0 再判；
3. **curl 默认 UA**：命中 UA 分流桩 `200/16B {"success":true}`，看着通但没信息量；
4. **只试了 `/health`**：健康检查族命名不统一，至少并测 `/healthz /health /readyz /health/live /health/ready /status /metrics /version`；
5. **把 nginx 原生 404 当「端点不存在」就收工**：应先确认自己打的是正确 vhost（SNI/Host 与 DNS 一致），否则默认 server 会掩盖真实路由；
6. 子域未注册 → 落到 nginx default server，返回固定体积 404，需与真端点区分。

## 证伪条件
- `/healthz` 返回 401/403 或要求会话令牌；
- 或返回 HTML（nginx / SPA 兜底页）；
- 或该子域解析到 CDN 段且响应带 `cf-ray`——此时泄露的是边缘配置，不能推断内部服务真实标识。