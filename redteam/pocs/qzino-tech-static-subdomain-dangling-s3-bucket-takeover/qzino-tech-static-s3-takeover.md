# static.qzino.tech 悬空 S3 桶引用（子域接管面）

## 结论（区分已实证 / 可推导）

| 判断 | 状态 | 依据 |
|---|---|---|
| 子域 static.qzino.tech 是真实 Cloudflare 代理记录 | 已实证 | DoH A 记录 = 104.21.74.101 / 172.67.201.198 |
| 该子域回源到一个**不存在**的 S3 桶，桶名 = static.qzino.tech | 已实证 | CF 透传 S3 原始 404 + x-amz-request-id 6GM736S5WASGS3KD + `<BucketName>static.qzino.tech</BucketName>` |
| 同主体其它桶存在（排除"整批桶都没了"） | 已实证 | qzino.tech / dev.qzino.tech 直连 S3 均 403 AccessDenied |
| 桶名可被任意 AWS 账号在 eu-central-1 注册 | 已实证（NoSuchBucket 即空闲） | 直连 static.qzino.tech.s3.eu-central-1.amazonaws.com → 404 NoSuchBucket |
| 注册后可接管 static.qzino.tech 托管攻击者内容 | **未实证（可推导下一步）** | 未创建任何云资源；需 200 + 攻击者内容才算成立 |

## 前置条件

- 仅需公网出网，无任何凭据。
- UA 必须是浏览器类：默认 curl UA 会先撞 Cloudflare WAF 得 403 challenge，看不到回源真实状态。
- 本机若挂系统代理，必须 `--noproxy '*'`（requests 用 `trust_env=False`），否则回显来自代理/CDN 边缘，无法归因桶状态。

## 复现请求与判据

### 1) 子域侧一发定性

```http
GET /anything.txt HTTP/2
Host: static.qzino.tech
User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36
```

```http
HTTP/2 404
server: cloudflare
x-amz-request-id: 6GM736S5WASGS3KD

<Code>NoSuchBucket</Code>
<Message>The specified bucket does not exist</Message>
<BucketName>static.qzino.tech</BucketName>
```

判据三连：① 404；② 有 `x-amz-request-id`（证明是 S3 产生的，不是 CF/应用自己的 404 页）；③ body 是 S3 XML 且 `<BucketName>` 回显桶名。

### 2) 直连 S3 确认桶名空闲

```http
GET / HTTP/1.1
Host: static.qzino.tech.s3.eu-central-1.amazonaws.com
```

```http
HTTP/1.1 404
<Code>NoSuchBucket</Code>
<Message>The specified bucket does not exist</Message>
```

→ 桶名当前无人占用，S3 桶名全局唯一、先到先得。

### 3) 对照组（必做，排除假象）

```http
GET / HTTP/1.1
Host: qzino.tech.s3.eu-central-1.amazonaws.com
```
```http
HTTP/1.1 403
<Code>AccessDenied</Code>
```

`dev.qzino.tech.s3.eu-central-1.amazonaws.com` 同样 403 AccessDenied。
→ 同主体其它桶存在且受策略保护；所以 404 只出现在 static，是真正的悬空引用，而不是"桶名规则不同/整批桶被删"造成的批量 404。

### 4) 排除泛解析

```http
GET https://cloudflare-dns.com/dns-query?name=static.qzino.tech&type=A
accept: application/dns-json
```
```json
{"Answer":[{"type":1,"data":"104.21.74.101"},{"type":1,"data":"172.67.201.198"}]}
```

→ 真实 CF 代理记录（非泛解析）。再查两个随机标签（如 `zzz-<rand>.qzino.tech`），若随机标签也解析到同一组 IP，则为泛解析，本判断作废。

## 接管步骤（推导，本次未执行）

1. 用自控 AWS 账号在 **eu-central-1** 创建桶，桶名必须严格等于 `static.qzino.tech`。
2. 上传 `index.html`（或任意对象），关闭/无需公开读（CF 回源用自己的身份即可，取决于是否 OAC）。
3. 重放步骤 1 的请求，**判据：200 且返回攻击者内容** → 接管成立。这是唯一实证判据。
4. 若 CF 开了 OAC / 私有回源策略，注册桶后仍可能 403 → 该场景不构成可接管面，判断作废。

证伪条件：创建同名桶后 CF 仍返回原应用内容或 403，说明回源并非该桶（回源 Host 被改写/有私有端点），本判断作废。

## 常见失败原因

| 现象 | 原因 / 处置 |
|---|---|
| 403 + Cloudflare challenge 页 | UA 太脚本化；换浏览器 UA，带 Accept-Language / Accept |
| 301 PermanentRedirect + `<Endpoint>` | region 猜错；按 Endpoint 改 region 重试 |
| 404 但非 XML、无 x-amz-request-id | 是 CF/应用的 404，根本没回源 S3，不能据此判悬空 |
| 结果时好时坏 / 指向代理 IP | 走了系统代理；加 `--noproxy '*'` / `trust_env=False` |
| 子域 NoSuchBucket，但直连同名 S3 是 403 | 回源桶名 ≠ 子域全称（Host 被改写）；以响应 `<BucketName>` 里的真实桶名为准 |
| 所有子域都 NoSuchBucket | 泛解析或桶名规则误判；先做随机标签基线 |

## 影响面

静态资源子域常被主站以 `<script src>` / `<link>` 引用；接管后是**同域可信源**：
- 任意 JS 注入（读同源 cookie/localStorage、劫持登录流程、伪造充值地址）
- 钓鱼落地页（URL 域名完全合法）
- 伪造更新包/下载文件

## 溯源

2026-11-11 本机 Windows / Git Bash curl + python DoH，针对 qzino.tech 的定向探测；未在任何云平台创建资源。
