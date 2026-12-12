# DO Spaces 桶匿名 ListMultipartUploads（GET /?uploads）

## 结论
S3 兼容对象存储的 `ListMultipartUploads`（`GET /?uploads`）在桶 ACL 误配时可被**匿名**调用，
返回 200 与 `<ListMultipartUploadsResult>` XML。它与对象读权限是**两个独立 ACL**：
同一桶的对象 `GET` 可以 403 AccessDenied，而 `?uploads` 仍 200。

## 实测记录（2026-11-06，DO Spaces nyc3，桶 service）
工作机 macOS，`curl --noproxy '*'` 直连，全程零凭据。

### ① 匿名 ListMultipartUploads（origin）
```
GET /?uploads&prefix=backup/ HTTP/2
Host: service.nyc3.digitaloceanspaces.com
（无 Authorization、无签名参数）
```
响应：
```
HTTP/2 200
content-type: application/xml

<ListMultipartUploadsResult xmlns="http://s3.amazonaws.com/doc/2006-03-01/">
  <Bucket>service</Bucket>
  <Prefix>backup/</Prefix>
  <MaxUploads>1000</MaxUploads>
  <IsTruncated>false</IsTruncated>
</ListMultipartUploadsResult>
```
探测时点 14:48Z 不在备份上传窗口，故 `<Upload>` 列表为空 —— 权限成立，但本次未泄露条目。

### ② CDN 端点同样放行（排除单节点差异）
```
GET /?uploads HTTP/2
Host: service.nyc3.cdn.digitaloceanspaces.com
```
→ HTTP/2 200，同样的 `<ListMultipartUploadsResult><Bucket>service</Bucket>…`（空）

### ③ 对照：同桶对象读被拒
```
GET /backup/pg_db/2026/11/06/<app>_2026-11-06T02:40:03Z.sql.gz HTTP/2
Host: service.nyc3.digitaloceanspaces.com
```
→ HTTP/2 403
```xml
<Error><Code>AccessDenied</Code><Message></Message><BucketName>service</BucketName>…</Error>
```
证明 `?uploads` 的 200 不是整桶匿名读，而是额外的匿名权限。

### ④ 证明"窗口内必有条目"：备份是 multipart 上传
```
GET /?list-type=2&prefix=backup/pg_db/2026/11/06/ HTTP/2
Host: service.nyc3.digitaloceanspaces.com
```
→ 200
```xml
<Key>backup/pg_db/2026/11/06/<app>_2026-11-06T02:40:03Z.sql.gz</Key>
<LastModified>2026-11-06T02:56:47.552Z</LastModified>
<ETag>"6c5d3e6e23d8a2d72c7abc2f73770d35-517"</ETag>
<Size>4332712988</Size>
```
36/36 份每日备份 ETag 均带 `-N` 分片后缀（493–517 片，约 8MiB/片）；
cron 于 02:40:0xZ 起跑、02:54–02:59Z 完成，故每晚有 14–18 分钟的进行中窗口。

## 复现步骤
1. `curl -s --noproxy '*' -o lmpu.xml -w '%{http_code}' 'https://<bucket>.<region>.digitaloceanspaces.com/?uploads&prefix=<prefix>/'`
2. 判据：200 且 body 含 `<ListMultipartUploadsResult>`；`<Upload>` 有 `Key`/`UploadId`/`Initiated` 即拿到标识。
3. 空列表不是阴性 —— 换到目标的上传窗口（先用 ListBucket 的 ETag 分片后缀 + LastModified 推断 cron 时间）再打。
4. CDN 端点复测；对象读 403 对照；三者齐全才下结论。
5. 拿到 UploadId 后下一步：`GET /<Key>?uploadId=<UploadId>&partNumber=1`（本阶段尚未验证，属待验证方向）。

## 判据速查
| 现象 | 结论 |
|---|---|
| 200 + `<ListMultipartUploadsResult>`，有 `<Upload>` | 命中，拿到 Key/UploadId/Initiated |
| 200 + `<ListMultipartUploadsResult>`，空列表 | 权限成立，但不在上传窗口；隔窗口复测 |
| 200 但 body 是 HTML/SPA 首页 | 回落，假阳性，不是命中 |
| 403 `<Code>AccessDenied</Code>` | 未开放此匿名权限，放弃 |
| 对象 GET 也 200 | 升级为整桶匿名读，另立条目 |

## 失败/误判常见原因
- 走了本机代理/SASE，200 是代理解析页而非 S3 响应 —— 一律用 `--noproxy '*'`，以响应体 XML 为准。
- 在非上传窗口打，空列表被误读为"没有该权限"。
- 只测了 origin 或只测了 CDN，未做两端对照，误判为节点配置问题。
- 未做对象读 403 对照，无法区分"额外匿名权限"与"整桶放行"。

## 修复建议（供报告引用）
- 桶 policy 中不要把 `s3:ListBucket*` 通配授予 AllUsers；只给 `s3:GetObject` 到需要的公开前缀。
- `s3:ListBucketMultipartUploads` 永不应授予匿名主体；分片上传完成后及时 Abort 残留 Upload。
