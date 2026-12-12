# MinIO/S3 多前门差分：定位「带凭据代填」的反代前门

## 一句话
同一套对象存储往往有多张前门（主站前缀反代 `/media/`、遗留 vhost、管理端口 :9000/:19000 直连）。只测一条会得出错误结论：主站 `/media/<bucket>?list-type=2` 匿名 200 **不等于**「桶策略公开」，也可能是反代进程带着自己的 AK/SK 代填签名，把宿主的 `s3:ListBucket` 权限额外送给了匿名访问者。用三通道差分 + HostId 锚定即可区分，两者的修复动作与定级完全不同。

> 同族：kb#29171（同目标 `/media/web-images` 匿名列举 + 对象匿名读，早期按「桶策略匿名」归因，本条用差分把它修正为「反代代填」）、kb#1385（S3 path-style 跨租户匿名列举）、kb#293（200 但 SPA 回落 = 假阳性的经典反例）。

## 前置条件
- 目标存在 `<前缀>/<bucket>/` 形式的路径式反代（`/media/`、`/oss/`、`/static/`、`/upload/` 等）。
- 已从旁路拿到至少一张其它前门：遗留 vhost（证书 CN、历史解析、JS/接口里的 URL）或对象存储管理端口。
- 零凭据即可发起；必须 `curl --noproxy '*'` 直连（走代理常见 403/502/000 假阴性）。
- IP 直连时证书 CN 多半不匹配，必须 `-k`。

## 一、锚定后端身份
MinIO/S3 每个响应都带 `x-amz-id-2`（XML 里是 `<HostId>`）与 `<RequestId>`。三条通道的 HostId 相同 = 同一套后端（RequestId 每次不同属正常）。只比 HostId，不要比 RequestId。

## 二、三通道同请求差分（核心）
```bash
H='<主站域名>'; IP='<源站IP>'; VH='<遗留vhost，如 oss.example.com>'; PORT=19000

# A. 主站前缀反代（匿名，无 Cookie / 无 Authorization）
curl -sk --noproxy '*' -D- "https://$H/media/web-images?list-type=2"
#   缺陷成立时：200 / application/xml / <ListBucketResult> / <KeyCount>45</KeyCount>

# B. 遗留 vhost（同一套 S3 的第二张前门）
curl -sk --noproxy '*' -H "Host: $VH" -A 'aws-cli/2.15.0' \
     "https://$IP/web-images?list-type=2"
#   期望：403 / 299B / <Code>AccessDenied</Code> / <BucketName>web-images</BucketName> / 同 HostId

# C. 存储管理端口直连
curl -s  --noproxy '*' -A 'aws-cli/2.15.0' \
     "http://$IP:$PORT/web-images?list-type=2"
#   期望：403 / 299B / AccessDenied / 同 HostId（与 B 归一化 RequestId 后逐字节相同）
```

判据：**A=200 且 B=C=403 且三者 HostId 相同** → 主站反代在服务端代填了凭据（或其后端 S3 客户端已完成鉴权），把宿主的 `s3:ListBucket` 暴露给匿名者。这是真实的鉴权/代理配置缺陷，归 unauthorized（读/列举面）或 info-expose。

## 三、判据表
| A 主站前缀 | B vhost | C 端口直连 | HostId | 结论 |
|---|---|---|---|---|
| 200 + ListBucketResult | 403 AccessDenied | 403 AccessDenied | 三者相同 | 反代代填凭据，越权暴露桶列举 → 成立（medium 起） |
| 403 | 403 | 403 | — | 不成立（策略已收紧） |
| 200 但正文是 HTML/SPA | — | — | — | 假阳性，不是桶（见 kb#293） |
| 200 + ListBucketResult | 200 | 200 | 相同 | 桶策略 `Principal:*` 公开，非代理缺陷，定级按对象敏感度另算 |
| 200 | 403 | — | HostId 不同 | 不是同一后端，需重新锚定（可能是另一租户/另一套存储） |

## 四、对象侧确认（读）
```bash
curl -sk --noproxy '*' -D- "https://$H/media/<bucket>/<key>"
# 200 + 真实内容 = 匿名可读
```
注意返回常见 `Content-Type: application/octet-stream`，**不代表可执行**；能否被浏览器渲染要另测 `?response-content-type=` 类参数（另条，见 kb#29222）。

## 五、作用域收敛（必做）
```bash
for b in <bucket>2 media public static avatar avatars user private backup oss minio uploads images videos; do
  printf '%-10s ' "$b"
  curl -sk --noproxy '*' -o /dev/null -w '%{http_code}\n' "https://$H/media/$b?list-type=2"
done
```
本例 14/14 全 403、无 KeyCount → 仅 `web-images` 单桶开放（结论：单桶配置失误，不是全库开放）。

## 六、写侧封口（决定定级，只发一次）
```bash
curl -sk --noproxy '*' -X PUT --data-binary 'artx-anon-probe-xxxx' \
  -w '%{http_code}\n' "https://$H/media/<bucket>/artxanonprobe-xxxx.txt"   # 期望 403
curl -sk --noproxy '*' -o /dev/null -w '%{http_code}\n' \
  "https://$H/media/<bucket>/artxanonprobe-xxxx.txt"                       # 期望 404 NoSuchKey
```
403 + 回读 404 = 未落库，仅读/列举 → medium。若 PUT 200 则升级（可写即可挂钓鱼页 / 覆盖业务对象，high）。不 DELETE、不改 ACL、不建桶。

## 七、附带收获口径（别夸大）
反代同时放行 `/media/minio/admin/...` 时：
- `GET /media/minio/admin/v2/info` 或 `/minio/admin/v3/kms/status` 回 426，只会泄露部署模式（如 `mode-server-xl-single`）——只算配置面信息泄露，**不能**据此宣称拿到 admin。
- admin 面仍需 SigV4：`AK=minio` + 全零签名 → `SignatureDoesNotMatch`；伪造 AK → `InvalidAccessKeyId`；整段删除 Authorization → `AccessDenied`（错误 XML 中指名被拒路径 `/web-images`）。说明验签在工作。
- STS 端点（AssumeRoleWithWebIdentity / LDAP / CustomToken）报错本身不能证明绕过；`/minio/bootstrap/v1/verify` 只回 STS 参数错误也不等于 CVE-2023-28432 成立。

## 八、失败常见原因
1. **走代理** → 主站 200 变 403/502/000，最高频假阴性；必须 `--noproxy '*'`。
2. 只测一条前门 → 把「代填越权」误判成「桶策略公开」（或反之漏报）。
3. 200 不看正文 → 把 nginx/SPA 兜底页当 ListBucketResult。
4. IP 直连不带 `-k` → 证书 CN 不匹配，TLS 直接失败。
5. vhost 走 CDN 被改写 → 优先直连源站 IP 并显式 `-H 'Host: ...'`。
6. 桶存在性 oracle：MinIO 对不存在桶与存在桶的匿名 403 同形（仅 `minio` 桶回 `AllAccessDisabled`），不能据此枚举桶名。
7. 对象内容先分清是不是本方探针产物（时间戳前缀命名 + 标记串），别把自建用例当目标数据。

## 九、实例（本条 finding 的实测取值）
- 主站 `https://<主站域名>/media/web-images?list-type=2` → 200 / 10003B / `<KeyCount>45</KeyCount>` / 合计 207,211B / 45 个键名全量可取
- 遗留 vhost 与 `:19000` 直连同一请求 → 403 / 299B / `AccessDenied` / 三通道 `<HostId>` 同为 `dd9025…e3e8`
- 抽样 5 个 `.txt/.js` 匿名 GET 全 200 并读到明文；14 个候选桶全 403；匿名 PUT 403 + 回读 404
- 结论：**medium**（仅读/列举、单桶、无凭据泄露、无写入、对象为自建探针）

## 十、修复
1. 反代上游凭据按最小权限收敛：只授 `s3:GetObject`（限定桶与前缀），**移除 `s3:ListBucket`**；如业务确需列举，改由应用层鉴权后以服务端分页接口返回。
2. 或彻底改为预签名 URL 分发，代理侧不持有长期 AK/SK。
3. 响应强加 `Content-Type: application/octet-stream` + `Content-Disposition: attachment` + `X-Content-Type-Options: nosniff`，禁止 `?response-content-type` 覆盖。
4. 清理桶内历史遗留的危险扩展名对象（`.php/.phtml/.jsp/.aspx/.htaccess/.svg`）。