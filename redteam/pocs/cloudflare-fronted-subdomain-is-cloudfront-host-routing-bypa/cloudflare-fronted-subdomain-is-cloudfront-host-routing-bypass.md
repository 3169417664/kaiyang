# Cloudflare 前置域名实为 CloudFront 分发：任意边缘 IP + Host 头命中分发，绕过 CF 挑战直连源站

## 适用面 / 原理

某子域在 DNS 上解析到 Cloudflare（浏览器路径返回 `cf-mitigated: challenge`），但它**背后的真实前端不是 CF 的源站，而是一个 CloudFront 分发**。CloudFront 按 **HTTP Host（`:authority`）** 选择 distribution/origin，**SNI 不参与路由**。因此任意一个能路由到 CloudFront 的边缘 IP，只要把 Host 设成该域名，就直接命中了对应分发——完全跳过 Cloudflare 的 Bot 挑战 / WAF / 限流，拿到的是源站（S3 桶、ALB、ECS、API Gateway…）的原始响应。

适用：Cloudflare 挡在前面、打不动（challenge / 403）的资产，怀疑/已知真实边缘是 CloudFront（对象存储子域、静态资源子域、埋点子域最常见）。

## 前置条件

1. 目标域（或其子域）在 Cloudflare 之后，正常路径返回 `cf-mitigated: challenge` / 403。
2. 目标域实际是 CloudFront 分发（判定见下）。
3. 一个可路由到 CloudFront 的边缘 IP（任取一个即可，不要求与目标同 region）：
   - 公开 CloudFront IP 段（AWS 公布的 `ip-ranges.json` 中 `CLOUDFRONT` service 段）；
   - 本目标其它已确认走 CloudFront 的子域/主域解析出的边缘 IP；
   - 历史解析（被动 DNS）里出现过的 CloudFront 边缘。
4. **本机若有系统代理，必须 `--noproxy '*'`**，否则流量被代理按域名拉回 Cloudflare，实验结论全废。

## 复现步骤

### ① CF 基线（证明被挑战）

```bash
curl -sS -D - -o /dev/null --noproxy '*' \
  "https://<SUBDOMAIN>/<OBJECT_PATH>"
# 期望：HTTP/2 403
#       cf-mitigated: challenge
#       server: cloudflare
```

### ② 直连 CloudFront 边缘（核心一步）

`--resolve` 同时把 SNI 和 Host 置为该域名，指向任意 CloudFront 边缘 IP：

```bash
curl -sS -D - --noproxy '*' \
  --resolve <SUBDOMAIN>:443:<CF_EDGE_IP> \
  "https://<SUBDOMAIN>/<OBJECT_PATH>"
# 期望：HTTP/2 200
#       content-type: image/png
#       server: AmazonS3           ← 已到源站，不再有 cf-* 头
```

### ③ Host 路由矩阵（证明「按 Host 选分发、SNI 无关」，也是排除误报的关键）

用另一个子域（`<OTHER_SUBDOMAIN>`，同一域名体系下、已知走 CloudFront）做 SNI，只改 Host：

```bash
# SNI=<OTHER_SUBDOMAIN>，Host=<SUBDOMAIN> → 命中 SUBDOMAIN 的分发，正常返回
curl -sS -D - --noproxy '*' \
  --resolve <OTHER_SUBDOMAIN>:443:<CF_EDGE_IP> \
  -H "Host: <SUBDOMAIN>" \
  "https://<OTHER_SUBDOMAIN>/<OBJECT_PATH>"

# 同 SNI、同路径，Host 换成 <OTHER_SUBDOMAIN> → 落到另一分发，报错/不同响应
curl -sS -D - --noproxy '*' \
  --resolve <OTHER_SUBDOMAIN>:443:<CF_EDGE_IP> \
  "https://<OTHER_SUBDOMAIN>/<OBJECT_PATH>"
```

### ④ 阴性对照（必做）

未知 / 不存在的 Host 不应回落成任何业务内容：

```bash
curl -sS -D - --noproxy '*' \
  --resolve <SUBDOMAIN>:443:<CF_EDGE_IP> \
  -H "Host: www.<RANDOM>.example" \
  "https://<SUBDOMAIN>/"
# 期望：403 + CloudFront 的 "Bad request" 页（约 900 字节级），不是业务响应
```

## 判据

成立的三条同时满足：

1. CF 路径：403 + `cf-mitigated: challenge`（`server: cloudflare`）。
2. 边缘路径：200（或目标应有的业务码）+ **源站特征头**（`server: AmazonS3`、`x-amz-bucket-region`、`x-amz-request-id`、APIGW `apigw-requestid` 等），且**无 `cf-*` 头**。
3. Host 矩阵：固定 SNI 只改 Host，响应在两个分发之间切换；未知 Host 走 CloudFront 兜底错误页。

## 常见失败原因

- **本机代理没关**：`--noproxy '*'` 漏了 → 流量回 Cloudflare，永远看到 challenge。先用 `curl -v` 看实际连的 IP。
- **边缘 IP 选错 / 不在 CloudFront**：连不上、TLS 报错、或返回别的 CDN 的响应。换一个 CloudFront 段内的 IP。
- **以为「SNI 必须是目标域」**：不需要。SNI 随便（只要 TLS 能握手上），路由看 Host。但注意别用 HTTP/2 的 `:authority` 之外的去伪造——`-H "Host:"` 在 curl 的 HTTP/2 下会被映射成 `:authority`，正常生效；若目标对 `:authority` 有额外校验会 400，降级 `--http1.1` 重试。
- **子域根本不在 CloudFront**：直连任意边缘只会得到 CloudFront 的 403 Bad request（Host 不认识）。这属于**不成立**的结论，别硬报。
- **对象本身需要签名**：到源站了但返回 `AccessDenied`（S3 XML + `x-amz-bucket-region`）——说明通道成功、对象不公开。这也是有效结果：**证明了绕过了 CF，可以直接对源站面做后续验证**（列举、写探针、路径爆破都不再经过 CF 规则）。

## 后续利用面

通道打通后，对该子域的一切测试都在源站层进行，不受 Cloudflare WAF/挑战/限流影响：

- 对象存储：路径枚举、公开对象读取、`?list-type=2` 列举、bucket 写探针（记得回滚）；
- 源站应用：API 未授权、Host 头注入、缓存投毒绕过 CDN 缓存键、直连后可观察源站真实错误页/版本头；
- 限流绕过：CF 侧限流对该通道完全无效。

## 备注

同一 CloudFront 上通常挂着多个子域（s3 / uploads / tk / static / events …），逐个换 Host 试一遍，往往能炸出几个只在 CF 后面被隐藏的源站面。
