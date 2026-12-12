## 适用条件
- 目标是阿里云 OSS / AWS S3 / 兼容对象存储；桶名出现在移动客户端或前端二进制中，且用于下发 config/线路/域名/开关。
- 本方法验证的是"匿名对象级写权限 + 客户端消费"的组合，不是桶接管（桶级 ACL/Policy 往往仍 403）。

## 判据
1. 匿名 PUT 唯一键返回 200，GET 能读回同样字节，DELETE 返回 204 且随后 GET 404。**必须读回+删除复核**，排除代理/网关伪造 200。
2. 对根、常见前缀（config/、app/、pics/、line/）分别 PUT，确认是"全键前缀"还是"某前缀白名单"。
3. ListObjects（GET /?prefix=）、?acl、?policy、?website、?logging 全部 403 是常见形态：**403 只说明桶级操作被拒，不代表对象写被拒**，不要据此下"不可写"结论。
4. 客户端消费确认：
   - Android 原生：dex 字符串池搜 URL/键名。
   - **Flutter：URL 与 JSON 模型键在 lib/<abi>/libapp.so（Dart AOT），dex 内搜不到**；按 zip entry 逐字节搜，抓 URL 邻近的模型键（如 lineUrl/otcUrl/isDel）。
   - iOS 同理在 App.framework / Flutter.framework。
5. 完整性校验：检查服务端下发的 JSON 是否含 sign/signature/hash/timestamp 字段；没有则客户端无法验证来源，篡改即生效。若客户端硬编码了配置哈希/公钥，需进一步逆向确认（本方法不覆盖）。
6. 可信域托管：PUT .html 后 GET 看 Content-Type 与 Content-Disposition；若返回 Content-Disposition: attachment + X-Oss-Force-Download: true（阿里云桶级"强制下载"），则只能做下载分发，不能内联钓鱼页；?response-content-disposition=inline 通常需要签名，匿名会报 XML 错误。

## 无损验证流程（安全红线）
1. 备份原对象到本地并记 md5/ETag。
2. 构造"保留原有条目 + 追加一条验证条目"的副本（不要删除、不要替换原有线路），lineUrl 用保留域名（如 *.invalid）。
3. PUT 覆盖 → GET 读回确认新条目在 → **立即回写原始字节** → GET 比对 md5/ETag 与备份一致（cmp 通过）。
4. 不要在线上配置里指向自己的真实服务器去"抓真实用户凭据"：会劫持真实用户登录/交易流量，属不可接受的影响；验证到"可篡改 + 客户端信任"即可定级。

## 影响定级
- 对象为客户端 API/线路/域名基址 + 无签名校验 => 供应链配置篡改，可按 high/critical（视是否能劫持登录与交易）。
- 仅静态资源/图片 => low（可信域托管/内容污染）。
- 桶级操作可写（PutBucketPolicy/Acl/Website）另算，能改桶策略则可升级为桶接管。

## 坑
- 直连 OSS 节点在部分网络被过滤，需走平台记录代理出口；不要用自选代理。
- 不要用 GET /?acl 的 403 当作"桶私有"证据。
- 阿里云 OSS 与 AWS S3 同名桶可能是两个不同桶（区域/云商不同），一个可写不代表另一个可写；逐一实测。
- 对象可能无版本控制（?versioning 403），覆盖不可回滚——先本地备份。