# 阿里云 OSS 匿名读取面：hikari-test / hash / hash-video

## 结论

三个阿里云 OSS 桶对匿名用户开放**对象级 GetObject**（桶 ACL 公开读 / bucket policy 给 `*` 授 `oss:GetObject`）：

| 桶 | region | 随机不存在 key | ListObjects | 桶级子资源 | 匿名写 | CORS |
|---|---|---|---|---|---|---|
| hikari-test | oss-cn-hangzhou | 404 NoSuchKey | 403 | 全 403 | PUT/POST/DELETE 403 | 未开启 |
| hash | oss-cn-hangzhou | 404 NoSuchKey | 403 | 全 403 | PUT/POST/DELETE 403 | 未开启 |
| hash-video | oss-cn-shenzhen | 404 NoSuchKey | 403 | 全 403 | PUT/POST/DELETE 403 | 未开启 |

即「**可读不可列**」：只能猜 key，不能枚举；无写面、无跨源读取面。
本次为同一目标族里新发现的三个匿名可读桶（此前已知的匿名桶为 ho-temp / ho-video / jpgyl / ho-res）。

## 前置条件

- 公网 HTTPS 可直连 OSS 原生端点 `<bucket>.oss-cn-<region>.aliyuncs.com`
- 零凭据、零签名
- 本机若有 TUN / fake-IP / 全局代理：curl 加 `--noproxy '*'`，requests 用 `trust_env=False` / `verify=False`，
  否则拿到的是代理拦截页 —— 这是本类探测最大的假阳性来源。

## 目标端点

- `https://hikari-test.oss-cn-hangzhou.aliyuncs.com/`
- `https://hash.oss-cn-hangzhou.aliyuncs.com/`
- `https://hash-video.oss-cn-shenzhen.aliyuncs.com/`

阴性对照（同族私有桶，同一随机 key 必须 403）：`ho1.oss-cn-beijing`、`ho-bucket`、`ho-file`、`hikari`、
`hikari-web`、`hash-test`、`hash-cloud`、`hash-bucket`、`ho-archive`、`ho-images`、`ho-data`。

## 复现请求与判据

### 1) 匿名 GetObject 是否放行

```http
GET /zzz-<随机16hex>.txt HTTP/1.1
Host: <BUCKET>.oss-cn-<REGION>.aliyuncs.com
```

- 三桶均 → `404 133B <Code>NoSuchKey</Code><Message>The specified key does not exist.</Message>`

判据：**NoSuchKey = 匿名主体已通过 GetObject 鉴权，只是该 key 不存在** → 读取面开放。

阴性对照（同脚本同时段，全部 403，证明 404 不是 OSS 默认行为）：

```http
GET /zzz-<随机16hex>.txt HTTP/1.1
Host: ho1.oss-cn-beijing.aliyuncs.com
```

→ `403 <Code>AccessDenied</Code><Message>You have no right to access this object because of bucket acl.</Message>`

证伪条件：若目标桶对随机不存在 key 返回 403（与私有对照桶同构），则「匿名 GetObject 已放行」不成立。

### 2) 是否可列举

```http
GET /?list-type=2&max-keys=5 HTTP/1.1
```

- 三桶均 → `403 <Code>AccessDenied</Code><Message>The bucket you access does not belong to you.</Message>`
  → 可读不可列，无法穷举，只能猜 key。
- 桶级子资源 `?acl /?policy /?website /?cors /?versioning /?referer /?tagging /?logging /?lifecycle` 全 403。
- ⚠ 部分桶的 LIST 会回 HTTP 200 但 body 是 AccessDenied XML，必须解析 body 的 `<Code>`，
  只看状态码会误判成「匿名可列举」。（本组三桶是直接 403。）

### 3) 匿名写 / 投毒面

```http
PUT /zzz-probe-<uuid>.txt HTTP/1.1
body: probe
```

- 三桶均 `403 <Code>AccessDenied</Code>`「You have no right to access this object because of bucket acl.」
- 同时 POST Object（multipart：key+file）403，DELETE 随机 key 403
  → 不存在对象投毒 / 篡改面。探针只用唯一随机 key，无残留。

### 4) CORS

```http
OPTIONS /zzz.txt HTTP/1.1
Origin: https://evil.example
Access-Control-Request-Method: GET
```

- 三桶均 `403 <Code>AccessForbidden</Code>...CORS is not enabled for this bucket.`
  → 无跨源读取面（与同族 ho-video 的 `Access-Control-Allow-Origin: *` 不同，不要跨桶套用结论）。

### 5) 猜键（唯一出数据路径）

三桶各跑了 1198 条常见备份 / 配置 / 凭据 / IPA 类 key，**全部 404 NoSuchKey，零命中**。
这是「未命中真实对象 / 未测完」，不是「桶为空」或「无影响」的结论。

## 影响面 / 诚实边界

- 已证明：任意未认证者只要知道 key，即可读取这三个桶内的对象 —— 对象存储读取面过度授权。
- 未证明：未取到任何对象内容，未取得备份 / DSN / 口令 / IPA。
- 唯一出数据路径：已知或可猜 key（前端 JS、APK/IPA 解包、manifest.plist、GitHub、Wayback、其它桶内引用路径等）。

## 失败 / 误判常见原因

- 本机代理 / TUN 返回拦截页 → 必须 `--noproxy '*'` / `trust_env=False`。
- 只看 HTTP 200 不解析 XML `<Code>` → 把「200 但 AccessDenied」误判成可列举。
- 未做私有桶 403 阴性对照 → 无法证明 NoSuchKey 是桶级放行。
- 桶名或 region 错 → 返回 `NoSuchBucket`，不是 `NoSuchKey`。
- 把「猜键 0 命中」当成「桶里没东西」——可读不可列时 0 命中只说明字典不够。

## 相关条目

- 通用三态判定脚本 + IPA/APK `ApkDownloadForbidden` 绕过：
  `code=aliyun-oss-anon-getobject-nosuchkey-apkdownloadforbidden-byp`
- ho-temp / ho-video 同族匿名读桶（含 CORS `*` 与 LIST HTTP 200 陷阱）：
  `code=aliyun-oss-ho-temp-ho-video-anon-getobject-cors`