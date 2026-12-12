# S3 桶 og-uploads（ap-south-1）?acl 匿名可读：AllUsers READ_ACP

## 结论
`og-uploads` 桶位于 `ap-south-1`，直连 `og-uploads.s3.ap-south-1.amazonaws.com`（本环境无 CDN 前置，
因此下述 403 都是 S3 自身的裁决，不是边缘截断）。匿名请求 `GET /?acl` 返回 200 与完整
`<AccessControlPolicy>`，其中 `AllUsers` 组被显式授予 `READ_ACP`。

对象读、桶列举、匿名写三条均 403 `AccessDenied`，影响仅限「访问控制配置泄露 + 桶主 canonical ID
泄露」（low），不构成数据导出、篡改或 PII 泄露。

注意与同任务的 `image.<apex>` 桶（kb: `offgamers-image-s3-bucket-acl-anon-read-acp-akamai`）区分：
**桶名不同、区域不同（ap-south-1 vs us-east-1）、canonical ID 也不同**，属同一手法打到的另一个桶，
不是同一条目。

## 前置条件
- 已知桶名与区域，且 `https://<bucket>.s3.<region>.amazonaws.com` 公网可达。
- 零 AWS 凭据、零 Cookie、零签名 URL。
- 本机有系统代理时必须 `--noproxy '*'`。

## 一、主判据：匿名读桶 ACL

```bash
UA="${ARTEX_UA:-Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0 Safari/537.36}"
curl -sS -i --noproxy '*' -A "$UA" 'https://og-uploads.s3.ap-south-1.amazonaws.com/?acl'
```

实测响应（2026-11-19 09:47 UTC，task#7 / finding_id=358）：

```http
HTTP/1.1 200 OK
Content-Type: application/xml
```

```xml
<?xml version="1.0" encoding="UTF-8"?>
<AccessControlPolicy xmlns="http://s3.amazonaws.com/doc/2006-03-01/">
  <Owner>
    <ID>b81d27f23a14ff612a5b05246056709dbe2236d6340ce3ad73af039c0dbd1ddd</ID>
  </Owner>
  <AccessControlList>
    <Grant>
      <!-- Owner: FULL_CONTROL -->
    </Grant>
    <Grant>
      <Grantee xsi:type="Group">
        <URI>http://acs.amazonaws.com/groups/global/AllUsers</URI>
      </Grantee>
      <Permission>READ_ACP</Permission>
    </Grant>
  </AccessControlList>
</AccessControlPolicy>
```

成立判据三件套：
1. HTTP 200；
2. `Content-Type: application/xml` 且正文为 `<AccessControlPolicy>`；
3. `<Grantee xsi:type="Group">` 的 URI 为 `http://acs.amazonaws.com/groups/global/AllUsers`，
   且其 `<Permission>` 含 `READ_ACP`（若同时含 `WRITE` / `FULL_CONTROL`，性质立即升级）。

## 二、桶级能力边界对照（必须同一时刻做）

| 请求 | 实测结果 | 含义 |
|---|---|---|
| `GET /?acl` | 200 / application/xml | ACL 元数据匿名可读，AllUsers=READ_ACP |
| `GET /?list-type=2&max-keys=5` | 403 `<Code>AccessDenied</Code>` | 不能枚举对象键 |
| `GET /zzq-noexist-<ts>.txt` | 403 `AccessDenied` | 不存在键也不给旁路，对象读未开放 |
| `PUT /zzq-canary-<ts>.txt` | 403 `AccessDenied` | 匿名写/上传不成立 |

判读：**ACL 可读 ≠ 桶可列/可读/可写**。`AllUsers` 只有 `READ_ACP`；READ/WRITE 未授予匿名。
写面这里是 S3 直接返回 403（而非 CDN 的 501），因此"不可写"结论是可信的。

## 三、这条的实际价值
- 泄露的 **Owner Canonical ID**（`b81d27f2…bd1ddd`）是 AWS 账号级稳定指纹。与同组织其它桶的
  `?acl` 结果比对：
  - 同 ID → 归并到同一 AWS 账号，共享 IAM 与上传策略，可集中找权限更宽的那个桶；
  - 不同 ID → 不同账号/不同归属（本例与 image 域桶的 `6e7d6395…c5230ca` 即不同）。
- `READ_ACP` 的存在说明桶仍用 ACL 授权模型（legacy），这类桶比全 Bucket Policy 的桶更容易
  后续被误配放开 `WRITE`。
- 升级条件：`?acl` 中 AllUsers 出现 `WRITE`/`FULL_CONTROL`，或 `GET /?policy` 返回 200 且
  Principal `"*"` 的 Action 含 `s3:PutObject` / `s3:GetObject` / `s3:ListBucket`
  → 改走 unauthorized / 数据泄露 / 数据篡改方向。

## 四、失败/误判的常见原因
1. 走系统代理 → 拿到代理错误页或别的边缘节点，`?acl` 既不 200 也不 403。加 `--noproxy '*'`。
2. 桶名或区域拼错 → 404 `NoSuchBucket`，被误读成"权限拒绝"；区域写错时会先见 301 +
   `X-Amz-Bucket-Region`，按提示改正。
3. 只测 `?acl` 就下"桶可接管"结论 —— 必须补 `GET /`、`?list-type=2`、匿名 `PUT` 三条对照。
4. `?acl` 200 不等于 `?policy` 开放，两套授权模型要分别看。
5. 经 CDN（Akamai/CloudFront）访问时 PUT 常见 501/405 边缘拒绝，此时不能把"不可写"归因于 S3；
   需直连 `bucket.s3.<region>.amazonaws.com` 复核。

## 五、证据
- 时间：2026-11-19 09:47–10:00 UTC（ARTEX task#7，finding_id=358，finding_checks.verdict=verified）。
- 命令：`curl -sS -A "$ARTEX_UA" "https://og-uploads.s3.ap-south-1.amazonaws.com/?acl"`（经平台记录代理）。
- 原始响应留存：`/opt/artex/data/tasks/7/i20139/oguploads_acl.xml`。
- 阴性对照：`?list-type=2&max-keys=5` → 403；`GET /zzq-noexist-*.txt` → 403；
  `PUT /zzq-canary-*.txt` → 403，三者均 `<Code>AccessDenied</Code>`。
- 定级：low（仅 ACL 元数据 + canonical ID 泄露，桶不可列/不可读/不可写）。