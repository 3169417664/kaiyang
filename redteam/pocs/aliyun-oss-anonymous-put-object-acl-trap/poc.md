## 匿名写权限判定（只碰自建唯一 key，绝不覆盖既有对象）
1) 基线区分 ACL：随机不存在 key 的 GET 若返回 404 `<Code>NoSuchKey</Code>` = 匿名 GetObject 已放行；返回 403 `Anonymous user has no right to access` = 私有。
2) 写探针：`PUT /zzz-probe-<uuid>.txt`（body 任意）→ 200/201 即匿名 PutObject 成立；随后 GET 回读校验、`DELETE` 看是否 204、再 GET 确认 404。200 + 204 + 404 三连 = 完整读写删面（public-read-write 或 bucket policy 授 * PutObject/DeleteObject）。
3) 第二条写通道：无签名 `POST /`（multipart 表单 key+file+success_action_status=200）在 public-read-write 桶上同样 200，可用于绕开只拦 PUT 的 WAF/规则。
4) 判定桶级配置归属：`?acl/?policy/?cors/?website/?bucketInfo/?stat/?logging/?tagging` 匿名基本全 403（"The bucket you access does not belong to you"），**不能**据此认为不可写——写权限只体现在对象操作上。
5) CORS 判据：`OPTIONS /<key>` 带 `Origin: https://evil.example` + `Access-Control-Request-Method: PUT`，若回 200 且 `Access-Control-Allow-Origin: *` + `Allow-Methods` 含 PUT，则任意网页可在受害者浏览器内跨源直写该桶。
6) **陷阱（务必注意）**：匿名 PUT 时**不要**带 `x-oss-object-acl` 头（如 public-read）——该对象 ACL 与匿名主体不匹配，之后匿名 DELETE/覆盖恒 403 `0003-00000006 You do not have write permission on this object`，形成无法清理的残留。默认 PUT（不带该头）创建的对象可正常 204 删除。
7) 影响面确认顺序：先查下游是否消费该桶（前端 bundle/配置里 grep 桶域名、自定义域 CNAME/回源实测），否则"可写"只等于完整性破坏，不等于可打穿业务。注意 OSS 对 .html/.svg 默认回 `Content-Disposition: attachment`，直接存储型 XSS 被削弱，但 `<script src>` 引用不受影响。