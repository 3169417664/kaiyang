# 邮件模板引用悬空 S3 桶（dangling bucket）：可被第三方认领 → 品牌图片注入

## 结论 / 适用面
面向用户的注册、验证码、找回密码等事务性邮件，模板内嵌的 logo / 社交图标等图片若指向
`<bucket>.s3.<region>.amazonaws.com`，而该桶在 S3 全局命名空间已无人注册（NoSuchBucket），
则任何第三方都能用自己的 AWS 账号创建同名桶并上传同名 key，使这些图片在**真实投递的品牌邮件**里
按第三方内容渲染 → 品牌伪造 / 钓鱼图形注入（邮件客户端禁脚本，**无代码执行**）。
另一面证据：模板资产实际已丢失但仍被引用，验证时 7 个图片全部裂图。

本质是「邮件/页面里的引用」与「存储实体」脱节，不是桶 ACL 配错。

## 前置
- 自建邮箱跑一次真实注册/验证码流程并**收到邮件**，从 `body_html` 取引用（唯一可靠来源，不要猜 URL）
- 零凭据，只需出网 443；只读 GET，串行 ≥1s/req
- 执行机挂系统代理 / TUN / fake-IP 时：`curl --noproxy '*'`（python `trust_env=False` / `ProxyHandler({})`），
  否则 404/403/响应体可能被中间层改写，判据全废
- RoE：只证明「该桶名可被第三方认领」；**不要 CreateBucket / PutObject / 发信**（创建同名桶是写操作，且会占用全局名）

## 步骤

### 0) 取引用
```bash
# 邮件 body_html 里形如：
#   <img src="https://<BUCKET>.s3.<REGION>.amazonaws.com/mail/logo.svg" ...>
#   ...另含 telegram / discord / twitter / medium / YouTube / footer 等同域 <img>
grep -oE 'https?://[^" ]+' body.html \
  | grep -Ei 's3[.-]|amazonaws|aliyuncs|myqcloud|r2\.|blob\.core' | sort -u
```
拆出 `<bucket>` / `<region>`，并把所有 key 列全（不要把 logo 当全部）。

### 1) 单键一击（主判据看错误体，不看状态码）
```bash
curl -sS --noproxy '*' -D - "https://<BUCKET>.s3.<REGION>.amazonaws.com/mail/logo.svg"
```
```http
HTTP/1.1 404 Not Found
Content-Type: application/xml
Server: AmazonS3

<?xml version="1.0" encoding="UTF-8"?>
<Error><Code>NoSuchBucket</Code><Message>The specified bucket does not exist</Message>
<BucketName><BUCKET></BucketName><RequestId>...</RequestId></Error>
```

### 2) 区域 + 全局双打（决定「全局是否未被占用」）
```bash
curl -sS --noproxy '*' -D - "https://<BUCKET>.s3.<REGION>.amazonaws.com/"             # 区域根
curl -sS --noproxy '*' -D - "https://<BUCKET>.s3.<REGION>.amazonaws.com/?list-type=2"
curl -sS --noproxy '*' -D - "https://<BUCKET>.s3.amazonaws.com/"                       # 全局端点
```
判读：
- 区域 与 全局 均 `404` + `<Code>NoSuchBucket</Code>`，且**无** `301 PermanentRedirect` / `x-amz-bucket-region`
  ⇒ 该名字在任何 region 都未被占用，**可被第三方认领**
- 全局 `301 PermanentRedirect` + `x-amz-bucket-region: xx` ⇒ 桶仍在别处存在，**判死**（按该 region 复测只为完整性）
- `403 AccessDenied` / `AllAccessDisabled` ⇒ 桶存在但私有，**判死**
- `200` + `<ListBucketResult>` ⇒ 桶存在且可列，转「对象存储匿名读」另一条打法
- `<Code>NoSuchKey</Code>` ⇒ 桶存在、键不存在，**判死**（不可认领整桶）

### 3) 阴性对照（必须做，否则 NoSuchBucket 结论不可信）
- 同运营方一个**已知存在**的桶打根路径，应回 `403 AccessDenied`（本例对照 `<KNOWN_BUCKET>.s3.amazonaws.com` → 403）
- 随机桶名 → `404 NoSuchBucket`（与目标桶同形）
- 两者合起来说明：判定依赖的是「全局端点无 301」这一二分，而不是「随便哪个名字都 404」

### 4) 模板内每个引用逐个过一遍
```bash
for k in logo telegram discord twitter medium YouTube footer; do
  printf '%-8s ' "$k"
  curl -sS -o /dev/null -w '%{http_code}\n' --noproxy '*' \
    "https://<BUCKET>.s3.<REGION>.amazonaws.com/mail/$k.svg"
done
```
避免「只有 logo 悬空、其余正常」的部分误判。

### 5) 把「发信域可冒发」与「邮件资产可认领」分开（关键口径）
```bash
dig +short TXT mail.<DOMAIN>
dig +short TXT _dmarc.mail.<DOMAIN>
dig +short TXT mail._domainkey.mail.<DOMAIN>
```
- SPF `... -all` + DMARC `p=reject` + 有 DKIM ⇒ 伪造 `From: @mail.<DOMAIN>` 会被拒收
  → 本缺陷**不是**发信域可冒发，而是邮件内嵌资源可被第三方认领
- 若 DMARC 缺失 / `p=none`，另立一条「可伪造发信」的发现，不要混报
- 同时核对其余引用主机（邮件服务商 track 域、社交官网域）是否均为官方服务；若都可控，唯一悬空点就是该桶

## 影响与边界
- 接管后对象以 `image/svg+xml` 出现在真实邮件的图片位 → 品牌伪造、钓鱼图形、诱导点击
- 邮件客户端通常禁用脚本，**无 XSS / 无代码执行**；影响面 = 所有收到该类邮件的真实用户
- 未接管时表现为全部裂图：模板资产丢失仍被引用，本身也是资产治理缺陷（可单独报低危）

## 常见假阴性 / 误判
- 只打区域端点：漏掉「桶在别的 region」的 301，或漏掉全局已被占用
- 只看 HTTP 状态码：`403 AccessDenied` 当成不存在；`404 NoSuchKey` 当成 NoSuchBucket
- 走代理未 `--noproxy '*'`：拿到中间层 200 / 改写体，结论反了
- 用页面、文档或历史截图里猜的 URL，而不是真实邮件 `body_html`：引用可能已更新
- CloudFront / CDN 前置域名会掩盖 NoSuchBucket，必须改打 S3 原生端点
- 把「图片裂了」直接等同于「桶不存在」：必须走第 2/3 步二分

## 实测样例（只读，脱敏）
```
邮件模板 7 个 img → https://dgakk.s3.ap-southeast-1.amazonaws.com/mail/*.svg
GET /mail/logo.svg                          → 404 NoSuchBucket (RequestId FMDEB08RMTYTN7BT)
GET https://dgakk.s3.ap-southeast-1.amazonaws.com/?list-type=2 → 404 NoSuchBucket
GET https://dgakk.s3.amazonaws.com/         → 404 NoSuchBucket（无 301 / x-amz-bucket-region）
GET https://ekb25app.s3.amazonaws.com/      → 403 <Code>AccessDenied</Code>（阴性对照：存在但私有）
mail/{logo,telegram,discord,twitter,medium,YouTube,footer}.svg → 逐个 404 NoSuchBucket
```

## 同一打法、不同引用面
- 官网/下载页 `<a href>` 直链悬空桶 → 恶意 APK 投递：见 kb `dangling-s3-bucket-claim-supply-chain-apk`
- 本条目是同一类「悬空桶认领」判定在**邮件模板引用**上的变体，第 2 步的区域/全局二分法两者一致