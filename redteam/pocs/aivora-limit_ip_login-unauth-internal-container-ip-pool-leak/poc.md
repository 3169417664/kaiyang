# Aivora POST /spot/api/limit_ip_login 匿名回显内网 Docker 容器地址池（信息泄露）

## 结论
`POST /spot/api/limit_ip_login` 零凭据可访问，恒返回 152B 配置信封，`data.domain` 是从 172.17.0.0/16（Docker 默认 bridge 网段）内网节点池随机下发的真实容器地址。
属**信息泄露（low）**：泄露内部拓扑与区域登录配置，不含凭据或用户数据；端点本身无 SSRF / 注入 / IDOR 原语。

## 入口
- 对外：`https://ws.aivora.com/spot/api/limit_ip_login`
- 上游：`api.aivora.com` 的 `/spot/api/limit_ip_login`
- 边缘可达 IP：`104.166.162.40 / .42 / .183`
- 关键头组合：`Host: ws.aivora.com` + `X-Forwarded-Host: api.aivora.com` + `platform: ANDROID` + 随机 `exchange-device-id`

## 前置条件
- 零账号 / 零 token / 零 Cookie / 零签名。
- 直连出口常被 CDN 以 `429 Access denied` 拦，需 socks 出口（本例 socks4a `72.194.42.156:4145`、socks5h `68.71.247.130:4145`）。
- 本机若有 TUN/fake-IP/全局代理，须 `--resolve` 钉边缘真实 IP 并显式走 socks，否则 HTTPS 会被按 SNI 重解回 CDN（假阴性）。

## 复现请求
```http
POST /spot/api/limit_ip_login HTTP/1.1
Host: ws.aivora.com
X-Forwarded-Host: api.aivora.com
platform: ANDROID
exchange-device-id: 7f3a9c2e-1a2b-4b21-0001
Content-Type: application/json

{}
```

```bash
curl.exe -s --socks4a 72.194.42.156:4145 \
  --resolve ws.aivora.com:443:104.166.162.42 \
  -H 'Host: ws.aivora.com' \
  -H 'X-Forwarded-Host: api.aivora.com' \
  -H 'platform: ANDROID' \
  -H 'exchange-device-id: 7f3a9c2e-1a2b-4b21' \
  -H 'Content-Type: application/json' \
  --data '{}' \
  https://ws.aivora.com/spot/api/limit_ip_login
```

## 响应（HTTP 200 / 152B）
```json
{"code":"0","msg":"Succeed","data":{"default_country_code_real":"840","domain":"172.17.126.152","default_country_code":"+1"},"message":null,"succ":true}
```

## 判据
1. HTTP 200，body 恰为 152B 五键信封。
2. `data.domain` 是 RFC1918 的 `172.17.x.x` 而非公网域名。
3. 重复请求（换 `exchange-device-id`、换边缘 IP、换 socks 出口，≥3.6s/枪）`domain` 漂移：
   - `172.17.126.152` × 12
   - `172.17.199.191` × 5
   - 历史另见 `172.17.216.29`
   ⇒ 内网节点池随机下发。
4. 交叉互证：`172.17.199.191` 同时出现在另一条 finding 的内网 linkAddr `http://172.17.199.191:8080/`，说明该 IP 是真实在跑的内网服务宿主，本端点则把整个节点池匿名对外下发。

## 边界（已实测证伪，勿重复试）
### 入参零消费 / 非 IDOR
`uid=10041174`、`account=<邮箱>`、`ip=8.8.8.8`、`ip=223.5.5.5`、`domain=example.com`、`country=CN&region=CN&platform=IOS`、`clientIp=8.8.8.8` 逐个替换；数组体 `[1,2,3]`；`X-Forwarded-For: 223.5.5.5` / `X-Real-IP` —— 响应逐字节同为 152B，国家码恒 `840/+1`，零分叉。

### 非 SSRF
`{"domain":"http://172.17.216.29/probe"}` → 同 152B，值未回显，耗时 T=2.33s 落在基线 2.1–3.0s 区间，无时延梯度 ⇒ 服务端不 fetch。

### 方法面
`GET /spot/api/limit_ip_login?ip=223.5.5.5&uid=10041174` → HTTP 200 / 118B
```json
{"code":"10001","msg":"An abnormal system, please contact the administrator.","data":null,"message":null,"succ":false}
```
（全局兜底信封），仅 POST 命中该 handler。

### XFH 不能当上游选择器
`X-Forwarded-Host: 172.17.199.191:8080 / 172.17.126.152:8080 / 127.0.0.1:8080` 打 `/partners/api/code` —— 三枪均 HTTP 200 / 75B，与 `XFH: api.aivora.com` 基线逐字节相同 ⇒ 只认已登记 vhost，IP:port 被忽略并回落默认上游。

### 绝对 URI 正向代理形态
```bash
curl --request-target 'http://172.17.199.191:8080/' -H 'Host: ws.aivora.com' https://ws.aivora.com/
```
对 172.17.199.191:8080 / 172.17.126.152:8080 / 127.0.0.1:8080 / localhost:8080 四值全部 HTTP 403 / 348B openresty `Forbid_code: 040001` ⇒ 边缘直接拒绝，不进入代理逻辑。

### 源站 8080 直连
`101.44.168.59:8080`、`101.44.168.105:8080`，以 `Host: api./ws./www.aivora.com` 请求 `/`、`/partners/api/code`、`POST /spot/api/limit_ip_login`、`/actuator/env`、`/v3/api-docs` 等共 10 枪 → 一律 HTTP 404 / 2178B CloudWAF「未找到」页 ⇒ 源站同样被 WAF 前置，非裸打内网 Spring 端口。

## 常见失败原因
- 直连出口被 CDN 429 → 换 socks 出口并降频（≥3.6s/枪）。
- 缺 `Host` / `X-Forwarded-Host` 组合 → 落到别的 vhost 或全局兜底（118B / code=10001）。
- 本机 fake-IP / TUN 劫持 SNI → 必须 `--resolve` 钉边缘真实 IP。
- 用 GET 探测 → 永远 `10001`，会把端点误判成不存在。

## 修复建议
1. `limit_ip_login` 不应把内部服务地址下发给客户端；应返回面向客户端的公网域名或由服务端内部完成路由。
2. 该 handler 纳入登录/签名校验（当前完全匿名）。
3. 内网节点选择逻辑与对外响应解耦，避免容器网络拓扑外泄。
4. 边缘代理明确拒绝绝对 URI 请求行与未经登记的上游选择头，杜绝未来 SSRF 转化。

## 价值定位
纯信息泄露，不产生 WebShell / 会话 / 隧道。价值在于一旦别处出现 SSRF / 代理原语，这张 `172.17.x` 地址表可直接用于选目标（`172.17.0.1` 网关、`172.17.x:8080` Spring 容器）。