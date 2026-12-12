# INFINI infini-assets S3 桶对象级匿名可读（bd-deck-cn → bdhtml.html）

## 结论一句话

`bd-deck-cn.infini.money` 是个纯跳转壳：`GET /` 返回 302 到
`https://infini-assets.s3.ap-east-1.amazonaws.com/bdhtml.html`，
而该 S3 对象对匿名 GetObject 开放 —— 无 Cookie、无 Authorization、无预签名即 200 下载 7,462,070 字节。
桶本身 ListBucket / 配置接口全 403，所以是**对象级**暴露，不是整桶公开。

定级 low 的理由：文稿是 pdf2htmlEX 生成的 14 页图片型 PDF（3840×2160 PNG 以 `data:` URI 内嵌），
`class="t"` 文本层计数为 0，PNG 只有 `pHYs` 块无 tEXt/iTXt/eXIf，本机无 OCR，
内容敏感度（客户/报价/条款）未能提取；"BD deck" 命名指向商务拓展材料，但未证实含敏感信息。
**不要**仅凭"商务材料"就抬到 high —— 先证明里面有客户名单/合同号再说。

## 前置条件

- 目标 HTTPS 可达，无需任何凭据；
- 出网不走平台代理（`--noproxy '*'`），S3 裸域名在代理下常被拦。

## 复现（三步定性）

### 1) 确认入口只做 302

```bash
curl -sk --noproxy '*' -D - -o /dev/null https://bd-deck-cn.infini.money/
```

```
HTTP/2 302
location: https://infini-assets.s3.ap-east-1.amazonaws.com/bdhtml.html
server: cloudflare
```

> 302 只是线索，S3 侧仍可能要签名，必须做第 2 步才能定性。

### 2) 匿名直取对象（决定性证据）

```bash
curl -sk --noproxy '*' -o /dev/null -D s3.hdr \
  -w '%{http_code} %{size_download}\n' \
  https://infini-assets.s3.ap-east-1.amazonaws.com/bdhtml.html
```

```
200 7462070
HTTP/1.1 200 OK
Content-Type: text/html
Content-Length: 7462070
ETag: "8ac85af66bf097cb8eb0f68d263a762f"
Last-Modified: Thu, 27 Nov 2025 09:14:18 GMT
x-amz-server-side-encryption: AES256
x-amz-bucket-region: ap-east-1
```

判据：`200` + 体积与 ETag 自洽 + 出现 `x-amz-bucket-region` / `x-amz-server-side-encryption`
= 匿名 GetObject 成立。`403 AccessDenied` 则路线结束。

### 3) 判"对象级"还是"整桶"

```bash
curl -sk --noproxy '*' 'https://infini-assets.s3.ap-east-1.amazonaws.com/?list-type=2'
```

```
HTTP/1.1 403 Forbidden
<Code>AccessDenied</Code>
```

同桶 `?acl ?policy ?cors ?tagging ?versioning ?location ?website ?uploads ?logging ?notification ?replication`
11 个接口全部 403；`bdhtml.pdf`、`bd.pdf`、`index.html` 等 18 个候选键也全 403。
→ 结论：**键到手即永久匿名可读**，无法遍历、无写面、无凭据面。

## 已探测清楚的边界（下次别重跑）

| 面 | 结果 |
|---|---|
| ListBucket / 11 个桶配置接口 | 403 AccessDenied（全拒） |
| 同桶其它候选键（18 个：bdhtml.pdf / bd.pdf / index.html …） | 403 |
| 兄弟主机 bd-deck / bd-deck-en / -hk / -sg / -jp / deck / bd | 无 DNS 记录 |
| bd-deck-cn 除 `/` 外路径 | 404 或 Cloudflare 403，无上传/执行面 |
| 页面内唯一非 data URL 链接 | `https://www.infini.money/business` |
| 页面内 HTML 注释里的腾讯 COS 预签名 URL | 已过期（q-sign-time 2025-11-27），重放 403；只含 SecretId `q-ak=<REDACTED>`，无 SecretKey，无法续签 |
| 第三方 COS 桶 `document-convert-1258344701.cos.ap-guangzhou.myqcloud.com` 的 `/`、`/output/`、`?prefix=output/` | 403，不可列举 |

## 利用价值评估

只能完成"匿名下载该份图片型文稿"。未取得凭据、会话、写权限或后台入口，
**不能沿此链推进到后台权限或资金操作** —— 按信息泄露处置，不要当入口点继续挖。

## 修复建议

1. 桶策略从"对象匿名可读"改为仅授权来源（CloudFront OAI / 短时效预签名）；
   对已泄露的 `bdhtml.html` 撤匿名读；
2. 页面里不要残留第三方预签名 URL（即便过期，SecretId 与桶名仍是情报）；
3. 对同族桶（infini-attachments-prod / infini-frontend-assets-v2 / infini-invoice-attachments-prod）
   统一审计桶策略，关闭匿名 GetObject / ListBucket。
