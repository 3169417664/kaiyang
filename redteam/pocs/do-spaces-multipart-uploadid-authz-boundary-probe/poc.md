# DO Spaces / Ceph RGW 匿名 multipart 利用边界（伪 uploadId 探测法）

## 适用条件
- 已确认目标桶匿名放行 `ListMultipartUploads`（`GET /?uploads` → 200 + `<ListMultipartUploadsResult>`）。
- 想判断「拿到窗口内真实 UploadId 后能做什么」，但当前不在上传窗口、手上没有真实 UploadId。
- 前提纪律：只发只读探针；**绝不能用真实 uploadId 发 Abort/Complete**（破坏生产备份）。

## 伪 uploadId 探测（零凭据、只读、无副作用）
把所有 multipart 操作指向同一个 key，uploadId 填一个随机假值 `FAKEUPLOADID...`，观察是 403 还是 404：

```bash
B=https://<bucket>.<region>.digitaloceanspaces.com
K=test/.cache/metrics-index.json        # 选一个匿名可读对象做对照

# 写面（应在 upload 解析前就被匿名鉴权拒绝）
curl -s -o /dev/null -w 'UploadPart %{http_code}\n'  -X PUT    --data x "$B/$K?partNumber=1&uploadId=FAKE"
curl -s -o /dev/null -w 'Complete   %{http_code}\n'  -X POST   --data '<CompleteMultipartUpload><Part><PartNumber>1</PartNumber><ETag>"abc"</ETag></Part></CompleteMultipartUpload>' "$B/$K?uploadId=FAKE"
curl -s -o /dev/null -w 'Abort      %{http_code}\n'  -X DELETE "$B/$K?uploadId=FAKE"

# 读面（判断鉴权先后）
curl -s -o /dev/null -w 'ListParts  %{http_code}\n' "$B/$K?uploadId=FAKE"
curl -s -o /dev/null -w 'withPN     %{http_code}\n' "$B/$K?uploadId=FAKE&partNumber=1"
curl -s -o /dev/null -w 'objPN      %{http_code}\n' "$B/$K?partNumber=1"     # 无 uploadId：partNumber 被忽略，返回整对象 200
```

## 判据
| 现象 | 含义 |
|---|---|
| 写类 PUT/POST/DELETE `?uploadId=FAKE` → **403 AccessDenied** | 匿名写面关闭；无法 UploadPart/Complete/Abort，即便拿到真实 UploadId 也不能注入/接管/中止备份 |
| 读类 GET `?uploadId=FAKE` → **404 NoSuchKey**（不是 403） | 读路径已通过桶读鉴权，只是在 upload 解析处失败 → 窗口内真实 UploadId 下 ListParts 可能放行 |
| 读类 GET `?uploadId=FAKE` → 403 | 连 ListParts 也要 `s3:ListMultipartUploadParts`，匿名不可读分片元数据 |
| 可读对象 `?partNumber=1`（无 uploadId）→ 200 整对象 | partNumber 只在 multipart 上下文生效 |

**关键结论（2026-11-06 实测）**：`GET /key?uploadId=` 是 ListParts，返回 `<ListPartsResult>` 分片**元数据** XML（PartNumber/Size/ETag/LastModified），**不返回分片字节**。因此“拿到 UploadId 后用 `&partNumber=N` 读出备份分片、绕过对象级 403”这一常见假设**不成立**；除非某实现存在非标准分片读扩展（需窗口内实测，返回 200 + 二进制才算）。

## 误判提醒
- 用真实 UploadId 做 Abort/Complete 是破坏性动作，禁止用于验证。
- 404 与 403 的差别是关键：403 表示鉴权层拒绝；404 NoSuchKey 表示已过鉴权、仅对象/上传不存在。
- 全程 `curl --noproxy '*'` 直连，以响应体 S3 XML 为准。
