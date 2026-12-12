# 反代 OSS 站点上传面验证法

## 判据 1：先确认回读走哪个 Host（最容易出假阴性）
同一个 OSS key，不同 Host 结果可能完全相反：
- 默认站点 Host（IP 直连 / 品牌主域）→ 200 + 真实字节（主站反代了 OSS 前缀）
- api 业务域名 Host → 404/150B openresty（该 vhost 不反代 OSS）

**结论：测「主站同源可读」时不要用 api 域名 Host，否则会把可读误判为不可读。**

## 判据 2：ListObjects 基本不可用
静态网站托管的桶对 `?list-type=2&prefix=...&max-keys=...` 会忽略 query，直接回 index.html（200 + 182KB HTML）。
`?acl/?uploads/?location` 类 subresource 才切到 API mode，通常 403 AccessDenied。
无签名 PUT → 403 `AccessDenied` + `x-oss-ec 0003-00000001`（bucket acl）。
⇒ 不要指望 ListObjects 枚举，改走 key 结构预测。

## 判据 3：key 可预测性必须"量化"而不是"看起来"
看到 `<uid>_<yyyymmddHHMMSS.SSS>.<ext>` 这种结构，做法：
1. 上传两个文件，取回吐 key，确认 uid 固定、时间戳逐发递增、精度到毫秒。
2. **对自己刚写入的那一秒**做 `{000..999}` 全扫（16 并发、12s 超时、只取状态码）。
3. 命中数应精确等于该秒内自己上传的对象数（本次 1000 发 / 65.6s / 命中 2 个，零误报）。
这一步把"理论上可预测"变成"实测可穷举"，直接决定漏洞定级。

## 判据 4：区分"可枚举"和"能读到他人数据"
- 同一 guest/匿名主体共享命名空间时，扫到的只是其他匿名上传者的对象。
- 用"他人时间窗"做对照扫描（本次两个整秒各 1000 变体 / 2000 发 / 0 命中）来界定危害范围，别把"可枚举"直接写成"可读他人 PII"。
- 私有目录（如 KYC）用的是服务端 32 位随机 hex，不可预测 —— 这类目录的危害是"零凭据可写入"，不是"可枚举读取"。

## 坑 1：扩展名 + 内容双嗅探
- 落盘扩展名由服务端内容嗅探决定，不看 filename，也不看 Content-Type。
- 图片按魔数分两支：PNG/JPEG 真实解码重编码（元数据丢、加 pHYs、JPEG 转 progressive）；GIF/BMP/WEBP 只验魔数、逐字节原样入库。
- 想用 GIF 魔数 + HTML 正文做 polyglot：`GIF89a<html>...` 会被 4112416 拒；含 `<img onerror>` 会触发阿里云 WAF 403/502。
- 预签名参数 `?response-content-type=text/html` → OSS 400 签名不匹配。
⇒ 同源 XSS / 脚本执行这条路在"内容嗅探 + WAF"双层下基本关闭，别反复试。

## 坑 2：路径穿越与业务线切换都无效
`filename` 里的 `../` 与绝对路径被完全忽略，仍落回默认前缀；`Upload-Business-Id` 是闭合白名单（本次仅 claim / KYC_HIP / publicityPlaza 三个），填别的字面量回 4112402。

## 坑 3：同一 handler 的不同业务线返回形态不同
- 公有桶业务线回**渲染完整的直链**（`https://<bucket>.oss-accelerate.aliyuncs.com/<prefix>/<key>`）
- 私有桶业务线回**占位符 + 预签名**（`{$WG_BUCKET_SITE$}/siteadmin/private/...?Expires=...&Signature=...`），占位符需自行替换成任一可用后端（主站 / accelerate / 区域 endpoint 三条都试）

## 可复用的探测顺序
1. 找前端 chunk 里的全部上传调用点，别只测一个入口（本次 4 个，其中 1 个被业务开关挡住）。
2. 每个入口 × Upload-Business-Id 白名单值，零凭据各发一发。
3. 拿到 key 后立刻做"默认 Host 回读 + 毫秒变体枚举"两步，定级靠这两步的数据。