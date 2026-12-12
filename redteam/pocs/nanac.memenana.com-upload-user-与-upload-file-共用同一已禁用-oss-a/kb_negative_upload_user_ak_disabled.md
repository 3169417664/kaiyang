# 阴性情报：nanac 上传写面已随 OSS AK 禁用整体关闭（2026-11-11）

## 现象（逐字）

```
POST /upload/user   HTTP/2 500   content-type: application/json;charset=UTF-8   content-length: 660
{"code":-1,"error":"The OSS Access Key Id you provided is disabled.\n
 [ErrorCode]: InvalidAccessKeyId
 [RequestId]: 6AF4828C6E4D9B3533051BB4      <- png 分支
 [RequestId]: 6AF482A31DB90E3832EBFF9F      <- html 分支（复测）
 [HostId]: raex-meta.oss-cn-shenzhen.aliyuncs.com
 ...<OSSAccessKeyId>LTAI5t6wfsNpHu593ZtaVGMW</OSSAccessKeyId><EC>0002-00000903</EC>..."}
```

- 与 /upload/file 的报错对比：**同 HostId（raex-meta）、同 OSSAccessKeyId（LTAI5t6wfsNpHu593ZtaVGMW）、同 EC 0002-00000903** → 两条端点共用同一 OSS 客户端/凭据，不是单条端点故障。
- 内容分支不影响结论：image/png（1x1，70B）与 text/html（80B，曾是 200 成功形态）都 500，说明失败发生在 OSS SDK 调用层、不是图片解码分支。
- OPTIONS /upload/user 仍 200 + allow: POST,OPTIONS（无 401），匿名可达未变；只是写不进去。

## 基线（用于判断后续是否被重新部署/覆盖）

- index https://nanac.memenana.com/nana/ → 200，3029B，last-modified 2026-11-11 11:54:16 GMT
- cdn.raex.vip/www/1794397925998/app.2221a29fb2222849.js → 200，126512B，etag "EB4086CCDF8CC30B41CF085CD61289FA"，content-md5 60CGzN+MwwtBzwhc1hKJ+g==，last-modified 11:54:17，sha256 7f746c37a11d66d4f44ae302c7938791418c6b35cee6d10a2452c1b4193ea52c
- 主站同名路径 /nana/app.2221a29fb2222849.js 同 sha、etag "6af45768-1ee30"、last-modified 11:54:16

## 判据

- 阴性成立：两条上传端点都返回 InvalidAccessKeyId，且无任何 cdn URL 返回。
- 反向判据（若出现则说明写面恢复）：/upload/user 返回 200 且 body 为一行 `https://cdn.raex.vip/user/<type>/<时间戳><随机>.<ext>`；或错误里出现另一枚 AK id。

## 当前包里上传端点的真实参数

app.2221a29fb2222849.js 全文只有一处 upload：`updateFile(e,t,a=1e3)` → FormData 字段 file / type / width / height / size（width=height=size=a，默认 1000）→ POST /upload/user。当前包**不含** /upload/file（历史发现接口，file+path，可覆盖线上 app.js，仅在 AK 有效时可用）。

## 影响与后续

- 「覆盖 index 引用的 www/1794397925998/app.2221a29fb2222849.js 做前端投毒」这条链**当前不可用**，不要重试。
- 该 AK id 只在本目标出现；其它目标（qitian.me/qtyl001.com 的 LTAI5tEsJU5pzpoUf3W11m6N、cn-hongkong presign 的 LTAI5tJGbu4ubAvnHEshRGsB）不在本任务 scope，不要混用。
- CDN 读面正常，且 cache-control max-age=604800；将来写面恢复时覆盖/回读必须带 ?cb= 随机串。
