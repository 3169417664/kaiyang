# 匿名 S3 ListBucket（CloudFront 前置的 APK 分发域）

## 结论
官方 APK 分发域根路径 `/` 未鉴权，匿名 GET 直接返回 S3 桶 `aws-text-001`（ap-southeast-2）的
`ListBucketResult`：175 个 APK 对象全量清单（Key / LastModified / Size / ETag / StorageClass），
合计 7,109,882,663 B（≈7.1GB），另有 `public/test.txt`（4B，MD5("test")）与 `tests3.apk`。
对象级 GetObject 同样匿名开放，清单内任一 APK 可直接下载。
CloudFront 行为仅放行可缓存方法（GET/HEAD），匿名 PUT/DELETE 被边缘 403，故不报写入面。

## 前置条件
- 分发域公网可达（HTTPS 443），无需任何凭据/Token/Cookie。
- 执行机若走系统代理/TUN，curl 必须 `--noproxy '*'`，Python requests 用 `trust_env=False`；
  否则代理拦截页会产生假 200/假 403，这是该类判定最大的假阳性来源。
- 证书链常不完整，用 `-k` / `verify=False`。

## 复现请求

### 1) 主判据：根路径列桶
```
GET / HTTP/1.1
Host: g03mcjxel.blszcx.com
User-Agent: <任意>
```
```
HTTP/1.1 200 OK
Content-Type: application/xml
Content-Length: 52713
Server: PWS/8.3.1.0.8
x-amz-bucket-region: ap-southeast-2
X-Cache: Miss from cloudfront
Via: 1.1 <dist>.cloudfront.net (CloudFront)

<?xml version="1.0" encoding="UTF-8"?>
<ListBucketResult xmlns="http://s3.amazonaws.com/doc/2006-03-01/">
  <Name>aws-text-001</Name>
  <Prefix></Prefix><Marker></Marker><MaxKeys>1000</MaxKeys><IsTruncated>false</IsTruncated>
  <Contents><Key>01UkTJnyUR_1.apk</Key>
    <LastModified>2026-08-07T13:34:05.000Z</LastModified>
    <ETag>"25a243c976a35219439fabd8c4db9d08"</ETag>
    <Size>68803069</Size><StorageClass>STANDARD</StorageClass></Contents>
  … 共 175 个 <Key>*.apk</Key> …
  <Key>public/test.txt</Key> <Key>tests3.apk</Key>
</ListBucketResult>
```

### 2) 对象级匿名下载
```
HEAD /0fj44uMusR_0.apk HTTP/1.1
Host: g03mcjxel.blszcx.com
```
```
HTTP/1.1 200 OK
Content-Length: 34774827
Content-Type: application/octet-stream
Server: PWS/8.3.1.0.8
X-Amz-Server-Side-Encryption: AES256
```

### 3) 桶内测试对象（佐证桶曾被写入测试文件）
```
GET /public/test.txt HTTP/1.1
Host: g03mcjxel.blszcx.com
→ 200, Content-Length: 4, body: test
  (ETag 098f6bcd4621d373cade4e832627b4f6 == MD5("test"))
```

### 4) 阴性对照：写面被边缘拦死
```
OPTIONS / HTTP/1.1
Host: g03mcjxel.blszcx.com
Origin: https://example.org
Access-Control-Request-Method: PUT
→ HTTP/1.1 403 Forbidden
  This distribution is not configured to allow the HTTP request method that was used
  for this request. The distribution supports only cachable requests.
```

## 判据
成立 = `GET /` 返回 200 + `application/xml` + 响应体 `<ListBucketResult><Name><bucket></Name>`，
且列出的 Key 全部 HEAD 200（证明是真实可获取的制品，而不只是畸形配置）。

不成立的情形：
- `GET /` → 403 `AccessDenied`：仅对象级 public-read（无 `s3:ListBucket`），改走已知 Key 的 HEAD 探测。
- `<Code>NoSuchBucket</Code>`：桶已删除/域已解绑（转而做桶名抢注/供应链评估）。
- 回 HTML 或 CDN 挑战页：该域落到静态站点或被 WAF 拦，与桶权限无关。

## 影响与复用价值
- 客户端版本全量枚举：`LastModified` 排序即构建时间线，可定位特定版本对象直下（仿冒/供应链/差异分析输入）。
- 品牌资产盘点：对象命名规律（`<12位混合串>_<n>.apk`）与总量可佐证分发链结构。
- 若同时存在公开静态下载页，可与 `data.json` 等清单交叉验证版本一致性。

## 定级说明
读面只到信息泄露（medium）：对象是公网可分发的安装包，不含用户数据；
写面已被 CloudFront 可缓存方法白名单封死，未观察到匿名写入/覆盖，故不上报 Critical 级篡改。