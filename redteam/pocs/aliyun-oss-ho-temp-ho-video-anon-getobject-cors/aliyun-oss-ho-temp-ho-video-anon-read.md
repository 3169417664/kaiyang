# 阿里云 OSS 匿名读取面：ho-temp / ho-video

## 结论
两个 OSS 桶对匿名者开放 GetObject：随机不存在 key 返回 404 NoSuchKey（证明已通过桶鉴权），
但匿名 ListObjects 被拒 → 可读不可列，只能猜 key；匿名 PUT 均 403，不存在写面投毒。
ho-video 额外配置 CORS `Access-Control-Allow-Origin: *`，任意网页可跨源读取该桶对象。

## 前置条件
- 公网 HTTPS 可达阿里云 OSS 原生端点 `<bucket>.oss-cn-<region>.aliyuncs.com`
- 零凭据、零签名
- 本机若有 TUN / fake-IP / 全局代理：curl 加 `--noproxy '*'`，requests 用 `trust_env=False` / `verify=False`，
  否则会拿到代理拦截页，这是本类探测最大的假阳性来源。

## 目标端点
- ho-temp：`https://ho-temp.oss-cn-shanghai.aliyuncs.com/`（oss-cn-shanghai）
- ho-video：`https://ho-video.oss-cn-beijing.aliyuncs.com/`（oss-cn-beijing）
- 私有阴性对照：`hapi.oss-cn-hangzhou.aliyuncs.com`、`ho-bucket.oss-cn-beijing.aliyuncs.com`

## 复现请求与判据

### 1) 匿名 GetObject 是否放行
```http
GET /zzz-<随机12hex>.txt HTTP/1.1
Host: ho-temp.oss-cn-shanghai.aliyuncs.com
```
- ho-temp → `404 384B <Code>NoSuchKey</Code><Message>The specified key does not exist.</Message><EC>0026-00000001</EC>`
- ho-video → `404 133B <Code>NoSuchKey</Code><Message>The specified key does not exist.</Message>`

判据：**NoSuchKey = 匿名主体已通过 GetObject 鉴权，只是 key 不存在** → 读取面开放。

阴性对照（同请求应为 403，证明 404 不是 OSS 默认行为）：
- `hapi.oss-cn-hangzhou` → `403 382B <Code>AccessDenied</Code><Message>You have no right to access this object because of bucket acl.</Message><EC>0003-00000001</EC>`
- `ho-bucket.oss-cn-beijing` → 同上 403 AccessDenied

证伪条件：若两目标桶也对随机不存在 key 返回 403 AccessDenied（与私有对照桶同构），
则「匿名 GetObject 已放行」不成立。

### 2) 是否可列举
```http
GET /?list-type=2&max-keys=5 HTTP/1.1
```
- ho-temp → `403 <Code>AccessDenied</Code><EC>0003-00000905</EC>` → 可读不可列
- ho-video → **HTTP 200，但 body 145B 为** `<Code>AccessDenied</Code><Message>The bucket you visit is not belong to you.</Message>`
  - ⚠ 关键陷阱：status_code 是 200，必须解析 XML `<Code>` 才能判为拒绝；
    只看状态码会把 ho-video 误判成「匿名可列举」。
- 桶级子资源 `?acl /?policy /?website /?cors` 均为 403（ho-video 为 EC 0003-00000905）。

### 3) 匿名写 / 投毒面
```http
PUT /zzz-probe-<uuid>.txt HTTP/1.1
body: probe
```
- 两桶均 `403 <Code>AccessDenied</Code>`「You have no right to access this object because of bucket acl.」
  → 不存在对象投毒 / 篡改面。探针只用唯一随机 key，无残留。

### 4) CORS
```http
OPTIONS /zzz.txt HTTP/1.1
Origin: https://evil.example
Access-Control-Request-Method: PUT
```
- ho-video → `HTTP 200`，`Access-Control-Allow-Origin: *`
  → 任意网页可跨源读取该桶对象（读取面可被第三方页面拉取）。

## 影响面 / 诚实边界
- 命中真实对象数为 **0**：~700 条备份/配置类 key 的定向猜解因预算中断，
  这是「未测完」而非阴性结论。
- 因此本条只证明「对象存储匿名读取面开放」，**不等于**已取得备份 / DSN / 口令 / IPA。
- 唯一出数据路径：已知或可猜 key（前端 JS、APK/IPA 解包、manifest.plist、GitHub、Wayback 等泄露源）。

## 失败 / 误判常见原因
- 只看 HTTP 200 不解析 body Code → ho-video LIST 陷阱。
- 未做私有桶 403 阴性对照 → 无法证明 NoSuchKey 是桶级放行。
- 本机代理 / TUN 返回拦截页 → 必须 `--noproxy '*'` / `trust_env=False`。
- 桶名或 region 错返回 `NoSuchBucket`，不是 `NoSuchKey`。

## 相关条目
- 通用三态判定脚本 + IPA/APK `ApkDownloadForbidden` 绕过：
  `code=aliyun-oss-anon-getobject-nosuchkey-apkdownloadforbidden-byp`