# MinIO S3 :9000 SigV4 AccessKey 存在性 oracle + 针对性 secret 字典爆破（未命中记录）

## 前置条件
- 目标 MinIO S3 端口公网可直连（GET / 匿名回 403 AccessDenied，响应为 XML S3 错误体）。
- 无需任何凭据。用 Python 手写 AWS SigV4 签名（botocore 亦可，手写更可控）。

## 步骤 1：AccessKey 存在性 oracle（差异枚举）
对每个候选 AK 构造签名请求：

```
GET / HTTP/1.1
Host: <host>:9000
Authorization: AWS4-HMAC-SHA256 Credential=<AK>/<YYYYMMDD>/us-east-1/s3/aws4_request, Signature=<任意合法格式签名，用假 secret 计算亦可>
x-amz-content-sha256: e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855
```

判据（关键差异）：
- `403 InvalidAccessKeyId` → AK 在服务端不存在
- `403 SignatureDoesNotMatch` → **AK 真实存在，仅 secret 未知**（oracle 命中）

实测（2026-11-11，60.205.204.35:9000）：40+ 候选 AK（akadmin/admin/root/单位名等）均回 InvalidAccessKeyId；唯 `minioadmin` 回 SignatureDoesNotMatch → AccessKey minioadmin 存在。

## 步骤 2：对命中 AK 做 secret 定向爆破
对 ak=minioadmin，用 275 组针对性 secret 重新签名逐个请求：
- minioadmin 系（minioadmin/minioadmin、minioadmin123、minioadmin@123 等）
- 单位/业务名系（业务拼音缩写、关联系统名、常见合作方名）
- 通用弱凭据字典

判据：任何一个回 200（或错误码变为非 SignatureDoesNotMatch 的 bucket 级错误）即命中。

实测结果：275 组全部 SignatureDoesNotMatch，**未命中**——弱口令路径证伪，触达 bucket 需换路径（Console 9001 登录面、配置泄露、CVE-2026-41145 streaming 签名绕过等，参考 kb #497/#407）。

## 失败时常见原因
1. 目标走了 nginx 前置或非标准 S3 路由，错误码不标准 → 先确认匿名 GET / 回标准 S3 XML。
2. 时间窗问题：Credential 里的 date 用本地时区导致 InvalidSignature 类干扰 → 与步骤 1 用同一 date 重新验证。
3. 高频请求触发限流/惩罚延时 → 请求间隔 >=2s，观察响应时间阶梯上升。
4. 该实例只暴露 S3、无 Console（9001 不通）→ AK oracle 仍有效，但 secret 只能从配置文件/泄露接口/CVE 路线拿。

## 关联
- finding 209（同机 DFS 暴露面）、202（同环境 UltraCRM loginAuth 协议）。
- 证伪条件：拿到正确 secret 且可列举 bucket，本条"不可直接利用"结论作废。