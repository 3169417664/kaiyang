# Azure Blob 容器匿名列举 + 对象直读（容器名来自 Flutter 客户端 libapp.so）

## 一句话

容器 ACL 被设成 `Container`（而不是 `Blob`/`Private`），任何人零凭据就能
`GET ?restype=container&comp=list` 拿到全量对象清单，并按清单直接 `GET` 对象正文。
容器名往往不是猜出来的，而是**目标 Flutter/移动端包里硬编码的 OSS 根**。

> 通用枚举脚本与分页/错误体判定矩阵见 kb:azure-blob-container-anon-list-enumresults-cdn，
> 本条只补两件事：① 从客户端包提取 OSS 根（含 Flutter 的 libapp.so）② 对象正文是
> 24 字节 base64 短值这种"按对象签名字段"时怎么解读与定级。

## 前置条件

- 只需公网可达 `https://<account>.blob.core.windows.net`，**不需要** SAS token / Cookie /
  Authorization / 任何自定义头。
- 已知（或能提取出）容器名。本类目标的容器名通常以字面量形式躺在客户端里。
- 本机若有 fake-ip 型代理 / 企业代理，curl 必须加 `--noproxy '*'`，否则会拿到代理页的假 200。
- 限速 ≥1–2s/请求；对列举接口高频请求容易被存储侧限流（TLS EOF / 连接重置）。

## 第 0 步：从客户端包提取 OSS 根（关键差异点）

Flutter APK：Dart 字符串常量落在 `lib/*/libapp.so`，明文可 `strings` 出来。

```bash
# 拿包 + 留证
curl -sS --noproxy '*' -o app.apk '<APK_URL>'; md5sum app.apk; ls -l app.apk

# 解包，定位 libapp.so（abi 可能多个：arm64-v8a / armeabi-v7a）
unzip -o -q app.apk -d apk_x
ls -l apk_x/lib/*/libapp.so

# 抠所有对象存储根：Azure / 阿里 OSS / S3 兼容
strings -a apk_x/lib/*/libapp.so \
  | grep -Eo 'https?://[A-Za-z0-9._-]+(\.blob\.core\.windows\.net)?(/[A-Za-z0-9._/-]*)?' \
  | grep -Ei 'blob\.core\.windows\.net|oss-|\.s3\.|cos\.ap-|obs\.' | sort -u
```

例：命中 `https://<account>.blob.core.windows.net/oss-img/`
→ account = 冒号前的第一段主机名，容器名 = 路径第一段 `oss-img`。

非 Flutter 包：`strings classes*.dex`、`aapt2 dump strings`、或 jadx 搜 `https://`。

## 第 1 步：定性（单发，30 秒）

```bash
ACC='<account>.blob.core.windows.net'
CT='oss-img'
curl -sS --noproxy '*' -k -D hdr.txt -o list.xml \
  "https://$ACC/$CT?restype=container&comp=list"
```

判据（三条同时成立才算成立）：

1. `HTTP/1.1 200 OK`；
2. `Content-Type: application/xml`，`Server: Windows-Azure-Blob/1.0 Microsoft-HTTPAPI/2.0`；
3. 正文首部形如
   `<EnumerationResults ContainerName="https://<account>.blob.core.windows.net/<container>">`
   且含 `<Blobs><Blob><Name>...`。

统计与取样：

```bash
grep -o '<Name>[^<]*</Name>' list.xml | wc -l          # 对象数
grep -o '<Content-Length>[0-9]*</Content-Length>' list.xml | awk -F'[<>]' '{s+=$3} END{print s}'  # 总字节
grep -c '<NextMarker>' list.xml; grep -o '<NextMarker>[^<]*' list.xml   # 非空则要翻页
```

翻页：`&marker=<URLENCODED_NEXTMARKER>` 循环，直到 `<NextMarker></NextMarker>` 为空
（脚本直接复用 kb:azure-blob-container-anon-list-enumresults-cdn 的 python 枚举器）。

## 第 2 步：证明对象正文匿名可读

从清单里挑一个对象，直读正文：

```bash
curl -sS --noproxy '*' -k -w '\n%{http_code} %{size_download}\n' \
  "https://$ACC/$CT/<BlobName>"
```

判据：200 + 非空正文（不是 XML 错误体、不是 404 BlobNotFound）。

## 第 3 步：看内容语义（决定定级）

本类容器常见内容形态：

| 形态 | 含义 | 处理 |
|---|---|---|
| 图片/前端静态资源 | 正常 CDN 素材 | 只算清单暴露，低危 |
| `*.json` 且统一 24 字节（base64 → 16 字节） | 按对象/按租户的短签名、密钥、映射值 | 提取后做关联：同名/同前缀 + 业务接口回显比对，判断是否为可复用凭据 |
| 测试残留（如 `stevenTest.json` = `{"name":"abcde","age":30}`） | 容器被任意人上传/测试过 | 强证据：非隔离生产私有桶；也提示匿名写可能开着 |
| 业务数据（订单/用户/日志） | 真实数据泄露 | 提级，统计条数与字段 |

> **不要**在他人生产容器上试 PUT/DELETE 去验证匿名写。仅凭 `x-ms-blob-public-access`
> 或已存在的测试残留对象即可在报告里标注"疑似匿名写"，把写权限留作后续授权范围内的动作。
> 定级不要拔高：只有确认里面是 PII/凭据/业务数据才上 high+，仅有对象清单+短值按 medium。

## 失败与常见原因

| 现象 | 含义 |
|---|---|
| 403 `PublicAccessNotPermitted` / `AuthenticationFailed` | 容器未开匿名 list。改测 object 级直读：随机键 403 而真实键 200 说明 ACL=Blob（只读不可列） |
| 404 `ContainerNotFound` | 容器名错：回客户端包里重新确认路径第一段，注意大小写与末尾斜杠 |
| 200 但返回 HTML | 打到了前端路由/代理页；检查 query 是否被吃掉、是否漏了 `--noproxy '*'` |
| 200 但正文是 XML 错误 | 参数拼错（比如 `comp=list` 被写成 `compList`），或被 CDN 改写 |
| 只有 5000 条 | 忘翻 `NextMarker` |
| 连续 TLS EOF / reset | 存储侧限流，冷却 60–90s 或换出口再试，别判死 |

## 取证与落库要点

- 保存 `list.xml`（含总大小/条数/ETag）、`hdr.txt`（含 `x-ms-request-id`、`Date`）、
  以及 2–3 个对象的原始 body，作为"零凭据"证据链。
- 报告里写清：容器名来源（客户端包内字面量）、对象总数、对象大小分布、是否含测试残留、
  是否证实含 PII/凭据（没证实就明确写"未证实"，别外推）。
- 容器 ACL 加固：改 `Blob` 或 `Private`；边缘对 `restype=container`、`comp=list`、`marker=`
  直接拒绝；客户端不要把内部桶当公开 CDN 根使用。