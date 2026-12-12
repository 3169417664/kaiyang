# 明文源站高位端口 = 与 443 同实例的第二入口（完全旁路反代层）

## 前提
- 目标为「反代（Caddy/nginx）+ 应用（Node/Express、Next.js、Go 等）」架构，应用进程在公网另听高位端口。
- 零账号 / 零 Cookie；只读 GET 即可定性。
- 必须 `curl --noproxy '*'` 直连；走代理会把元数据改写、并把出口统一，是本类最常见的假阴性来源。

## 变量
```
IP=<源站IP>; P=<源站端口>; D=<对外域名>
```

## 步骤与判据

### 1) 入口指纹（先判「是不是应用本体」而不是另一个反代）
```
curl -sS --noproxy '*' -D - "http://$IP:$P/"
```
判据：
- 无 `Server: Caddy` 一类反代头；框架原生头（Express/Next.js 等）；
- 非 HTTPS、无证书、无 CDN 头（无 `cf-ray` / `cf-cache-status` / `via`）。

### 2) 同实例自证（决定性，三条任二即可）
```
curl -sS --noproxy '*' -D - "http://$IP:$P/api/health" -o a.body
curl -sS --noproxy '*' -D - "https://$D/api/health" -o b.body
md5sum a.body b.body
```
判据：
- `ETag` 完全相同（本例 `W/"49-LM2Ie3gB9gLt8Ig2R+QOr7/VWo8"`）、`Content-Length` 相同、body md5 相同；
- 443 侧仅多反代头（本例 `via: 1.1 Caddy`）。
⇒ 同一后端实例，双入口。

### 3) 无 Host 校验
```
curl -sS --noproxy '*' -H 'Host: whatever.local' "http://$IP:$P/api/public/info"
curl -sS --noproxy '*' "http://$IP:$P/api/ext/v1/stats"
```
判据：直连 IP（无 SNI、任意 Host）返回与域名侧同刻响应 md5 相同的业务 JSON（本例 613B / 125B）。⇒ 应用不校验 Host，源站 IP 即完整业务入口。

### 4) 证明旁路了反代层的限速/防护/日志
在 443 侧制造明确的限速态（如注册接口 `429` + `Retry-After`），同刻打源站端口同路径：
```
curl -sS --noproxy '*' -o /dev/null -w '%{http_code} %{size_download}\n' -X POST "https://$D/api/ext/v1/register" ...
curl -sS --noproxy '*' -o /dev/null -w '%{http_code} %{size_download}\n' -X POST "http://$IP:$P/api/ext/v1/register" ...
```
判据：443 侧 `429`，源站侧仍 `404/400` 业务响应 ⇒ 反代层的限速、WAF、访问日志全部被跳过。

## 影响（该类形态的通用落点）
- **明文链路可窃听**：登录口令（如 `POST /api/admin/login` 单因子 body 仅 `{password}`）、会话令牌、注册返回的 `credential`（邮箱 + 接码 URL）与 `proxyUrl`（代理账号口令）、轮询结果等均在无 TLS 链路上传输。
- **防护无感旁路**：反代层的所有限速、封禁、审计与访问日志对源站端口不生效；同实例即同数据库、同密钥、同会话。
- **放大器**：与「限速桶按 XFF 分桶」组合时，可无限次口令/凭据尝试且不落日志。

## 常见失败原因
1. **走代理**：`--noproxy '*'` 缺失 → 返回 403/000/被改写，误判「不存在」。
2. **拿不到源站 IP**：先用证书反查（FOFA `cert="<域名>"` / crt.sh）、DNS 历史、子域解析比对定位非 CDN 段主机。
3. **只比状态码不比内容**：必须比 `ETag` + 长度 + body md5，否则无法排除「另一个同款应用」。
4. **忘了对照 443 侧同刻响应**：动态接口要用同一时刻的响应比 md5，避免内容随时间漂移导致误判。
5. **端口被 ACL 拒绝**：若源站端口仅对部分来源开放，先确认自己的出口是否在白名单内，再下「不可达」结论。

## 关联
- 同目标限速桶可绕过：kb#27871（`/api/admin/login`，XFF 分桶）。
- 同宿主其它明文系统（多系统共存，勿以单端口否定整机）：kb#27595 / kb#27599。
- 结构性同类：kb#1026（Next.js 源站 :3000 直连 + XFF 信任）、kb#28175（支付网关明文镜像端口，md5 逐字节相同）。