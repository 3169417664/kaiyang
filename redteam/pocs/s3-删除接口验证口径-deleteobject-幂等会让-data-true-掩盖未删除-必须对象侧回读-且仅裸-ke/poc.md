# 判定与复现步骤

1. 用受害/上传者账号上传一个无害样本对象，记下服务端返回的预签名 URL 与裸 key（`<prefix>/<32hex>.<ext>`）。
2. **对象存在性基线**：GET 该预签名 URL（注意：HEAD 常因签名方法不匹配回 403/405，必须用 GET），应 200 + 正确 Content-Type + 字节数。
3. 用攻击者账号对同一 key 调 delete（分别测试：完整 URL / 去 query URL / 裸 key 三种入参）。
4. **对象侧回读**：再用原预签名 GET：
   - 200 → 删除未生效（该入参形态是空操作）；
   - 403 AccessDenied（如 `not authorized to perform: s3:ListBucket on resource: arn:aws:s3:::bucket`）→ 对象已不存在（签名者无 ListBucket 时 S3 对 missing key 的返回），删除真实生效；
   - 404 NoSuchKey → 同样表示已删除。
5. 判断 key 是否可控：给上传接口追加 `dir/key/objectKey/filePath/filename` 等字段，若返回 key 仍为随机串，则无覆盖/劫持能力，影响上限为「已知 key 的删除」。
6. 检查桶是否公开可列（`?list-type=2`、`?acl`、无签名 GET 对象）；若 403，则 key 仍需外部泄露，影响为条件性破坏（如 KYC 证据销毁）。

# 坑
- HEAD 请求对预签名 GET URL 会 SignatureDoesNotMatch，误判为对象已删除。
- 服务端把 S3 幂等成功映射为业务成功，是「假成功」的根源；必须回读。
- 删除后 S3 403 而非 404 很常见（无 ListBucket 权限），别误判成签名过期；用删除前同一 URL 的 200 作对照。