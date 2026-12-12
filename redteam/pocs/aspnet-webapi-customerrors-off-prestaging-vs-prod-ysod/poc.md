# ASP.NET Web API customErrors=Off（预发布主机）—— 匿名 YSOD 堆栈 + 版本泄露

## 适用面 / 前置
- 目标有「预发布 / homologación / staging / homo / tst」对等主机，业务路径与生产一致。
- 应用为 ASP.NET（Web API v2 / MVC / WebForms 皆可）。指纹：`X-AspNet-Version`、`X-Powered-By: ASP.NET`，或 500 页含 `Server Error in '/' Application`。
- 存在会抛未处理异常的匿名端点：缺标量参数、抽象类型反序列化、非法路由段、无效枚举值均可。
- 零凭据。挂 fake-ip / 企业代理时必须 `curl --noproxy '*'`（Python `requests(trust_env=False)`），否则代理页会造出假 500/假 200 —— 本类第一误判源。≥1s/请求。

## 步骤 1：找到对等预发布主机
```bash
dig +short api.homo.<domain> @1.1.1.1
dig +short api-stg.<domain> @1.1.1.1
dig +short api.tst.<domain> @1.1.1.1
```
其它来源：生产站点 JS/config 里的 API base、证书 SAN、CT 日志、公开的 CI/文档域。

## 步骤 2：一发定性 —— 直接打会抛异常的业务路由
```bash
curl -sk --noproxy '*' -D pre.hdr -o pre.body \
  'https://api.homo.<domain>/api/v2/<Resource>/<Action>'
```
判据（全中才成立）：
- `HTTP/2 500` + `Content-Type: text/html; charset=utf-8`，字节数明显大于生产同路由；
- `<title>` 是**真实异常消息**（如 `Cannot create an abstract class.`）而不是 `Runtime Error`；
- 正文含 `Exception Details: System.<Xxx>Exception:` 与 `Stack Trace:` 段；
- 末尾含 `Version Information: Microsoft .NET Framework Version:4.0.30319; ASP.NET Version:4.8.4494.0`。

## 步骤 3：与生产做差分（关键证据形态）
```bash
curl -sk --noproxy '*' -D prod.hdr -o prod.body \
  'https://api.<domain>/api/v2/<Resource>/<Action>'
grep -o '<title>[^<]*</title>' prod.body
# 生产：<title>Runtime Error</title>
# 正文："the current custom error settings for this application prevent the details of the application error from being viewed remotely"
```
差分成立 ⇒ 泄露来自预发布环境 `customErrors=Off` / 未部署自定义错误页，而不是框架的必然行为。这一步也顺手确认了生产的错误页配置是正常的，报告里必须写清，避免被当成「全局框架缺陷」。

## 步骤 4：多点复现
换同前缀其它资源各打一发（如 `/api/v2/<OtherResource>/<Seg>/<Action>`），同一黄页即排除单路由偶发。

## 失败原因（常见误判）
- **走代理/fake-ip**：body 里没有 `Stack Trace`，通常是代理自身的 5xx 页面。
- **CDN 前置（Cloudflare/Akamai）**：被拦时返回 403 或挑战页，HTML 里没有 `X-AspNet-Version`，按 title/长度区分，别当 500。
- **预发布已上自定义错误页**：与生产同形，判不成立；换 `staging/tst/qa` 其它对等主机再试。
- **路由打偏**：200 + SPA 骨架（静态回落），不是错误页生效。
- **Web API 默认 JSON 错误**：500 但 body 为 `{"Message":"An error has occurred"}` ⇒ `customErrors=Off` 但未设 `IncludeErrorDetailPolicy=Always`，只能拿通用 JSON，价值降级。

## 价值边界
只拿到堆栈、物理路径（若有）、程序集与框架精确版本；**不构成直接 RCE**。用途：
1. 精确版本 → Nday 匹配（.NET Framework / ASP.NET / 业务程序集）；
2. 堆栈里的命名空间、类名、第三方库 → 推断服务分层与内部组件；
3. 物理路径 → 为后续文件读取/写入类漏洞提供落点；
4. 预发布与生产配置不一致本身可作为「预发布环境防护弱于生产」的横向入口证据。

## 操作注意
只发只读 GET，不构造 POST 触发业务副作用；预发布环境也遵守原任务的速率与并发约定（≤1 req/s）。