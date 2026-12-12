适用判据：
1) 有效 URL 形如 https://<bucket>.oss-accelerate.aliyuncs.com/<path>?x-oss-credential=...&x-oss-signature-version=OSS4-HMAC-SHA256；
2) 返回 JSON 里带 objectKey / headers(Content-MD5/Content-Type/x-oss-forbid-overwrite/x-oss-object-acl)。

实测逃逸清单（全部失败）：
- 签名 URL 路径改写：a/../../../../x.txt、..%2f、%2e%2e、绝对路径替换、去掉首段、加 ; → 403 SignatureDoesNotMatch
- 去掉 x-oss-forbid-overwrite / x-oss-object-acl 头只发 Content-MD5+Content-Type → 403 SignatureDoesNotMatch（头参与签名）
- fileType 里塞 \r\nx-oss-object-acl: public-read / \r\nContent-Type: text/html / \n x-oss-callback → 业务层 4105100 仅支持图片或视频
- fileInfos 内 path/objectKey/key/dir/folder/uploadPath/filePath/businessId、顶层 path/objectKey/dir/prefix/bucket 全部被忽略
- fileName 传遍历/绝对路径/evil.html 不影响 key 与后缀
- 对象名规律：objectKey = md5(客户端 fileMD5 字符串)，且 fileMD5 必须等于 base64(md5(body))，原像不可逆
- 读回：私有 ACL，多域名/多端点 GET 全 403/404

结论口径：能写不能读、不能控路径、不能覆盖、不能改 ACL 的 presigned PUT = 存储滥用/证据投放面，不是后台入口，不是 webshell 落地面；立刻转向其它面。