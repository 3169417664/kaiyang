# 泄露的阿里云 OSS AccessKey 有效性验证 + 生产桶匿名可列可读

## 结论

从公开代码仓/配置泄露的 OSS AccessKey 可直接用 STS `GetCallerIdentity` 判活（回 RAM 用户 Arn），
再用 OSS V1 签名 `ListBuckets` 拿到该账号下的生产桶名。同一桶往往还对**匿名者**开放
`ListBucket`/`GetObject`，因此「凭据泄露」与「桶公开」是两条独立可用的读取路径。
泄露 AK 的价值：确认归属账号（AccountId / RAM 用户名），并给出全部桶清单，为横向扩面提供地图。

> 与本目标同桶的匿名读面/2FA 二维码细节见本库条目 `oss-anon-listbucket-googlepin-totp-qr-seed-leak`（finding 650）。
> 根账号 AK 的完整接管链（ListUsers → CloudAssistant RunCommand → 取配置）见 kb#4691。

## 前置

- 已获得 `access-key-id` / `access-key-secret`。
  优先来源：GitHub/Gitea/GitLab 公开仓的 `application-prod.yml`、`application.yml`、`docker-compose.yml`、`.env`；
  对象桶里可匿名下载的 fat JAR / 配置包 / 备份包。
- 纯只读：只做 `GetCallerIdentity`、`ListBuckets`、`ListObjectsV2`、`GetObject/HEAD`；不 PUT/DELETE，不改 ACL/Policy。
- 出网：python3 `requests`（`trust_env=False`）或 `curl --noproxy '*'`。

## 步骤

### 1) 判活：STS GetCallerIdentity（RPC 签名）

```
GET https://sts.aliyuncs.com/?Action=GetCallerIdentity&Version=2015-04-01&Format=JSON
    &AccessKeyId=<AK>&SignatureMethod=HMAC-SHA1&SignatureVersion=1.0
    &SignatureNonce=<rand>&Timestamp=<UTC ISO8601>&Signature=<sig>
```

判据：`200` + `{"IdentityType":"RAMUser","AccountId":"<acct>","Arn":"acs:ram::<acct>:user/<name>"}`
- `Arn` 以 `:root` 结尾 ⇒ 主账号 AK（critical，按 kb#4691 继续）
- `:user/<name>` ⇒ RAM 子用户（本文场景），仍需单独确认其被授予的 OSS 权限

### 2) 列桶：OSS V1 签名 ListBuckets

```
GET https://oss-<region>.aliyuncs.com/
Date: <RFC1123 GMT>
Authorization: OSS <AK>:<base64(HMAC-SHA1(SK, CanonicalizedResource/Headers))>
```

判据：`200` + `<ListAllMyBucketsResult>`，逐个 `<Bucket><Name>` / `<Location>`。
（也可靠账户级端点 `oss.aliyuncs.com`，但按区域端点更稳。）

### 3) 匿名读面复核（不带任何签名）

```bash
curl -sS --noproxy '*' 'https://<BUCKET>.oss-<region>.aliyuncs.com/?list-type=2&max-keys=1000'
curl -sS --noproxy '*' -I 'https://<BUCKET>.oss-<region>.aliyuncs.com/user/kyc/<id>/front.jpg'
```

判据：列桶 `200` + `<ListBucketResult>`；对象 `200` + 合理 `Content-Length`/`Content-Type`。
KYC 类对象取 `HEAD` 即可证明匿名可读，**不要批量下载证件全文**。

## 影响与报告口径

- 「凭据泄露」：AK 有效且能列桶 ⇒ 泄露的密钥具备真实生产权限（可写面需另行授权验证）。
- 「对象存储公开」：匿名即可列/读 ⇒ 与 AK 是否泄露无关，任何人可访问。
- 同桶常见混合资产：`website/`（2FA 二维码、站点配置）、`NB-PAY/admin/`、`NB-PAY/merchant/`、
  `user/kyc/`（证件图）、聊天附件。报告按前缀分类统计对象数与字节数，不贴明文。

## 常见失败原因

| 现象 | 原因/对策 |
|---|---|
| `SignatureDoesNotMatch` | 参数排序 / RFC3986 编码 / 时间戳格式不合规；用官方 SDK 或核对规范化字符串 |
| `InvalidAccessKeyId` / 403 | AK 已禁用、被限权，或用了不匹配的 region 端点 |
| ListBuckets 403 但 GetObject 200 | 桶级策略禁止列举、对象级 public-read；按已知 key 直接 HEAD 判定 |
| 走代理返回 200 但内容异常 | 代理拦截页；加 `--noproxy '*'` 或 `trust_env=False` |
| 只拿到 AK 无权限 | 不要越权尝试其他账号资源；如实记录「AK 有效但仅限特定桶」 |