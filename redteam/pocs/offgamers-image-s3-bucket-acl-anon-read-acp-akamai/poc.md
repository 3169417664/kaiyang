# image.offgamers.com（Akamai 前置）S3 源站桶匿名读 ACL

## 结论
图片域 `image.offgamers.com` 边缘后接 AWS S3 源站桶（us-east-1）。桶 ACL 对匿名用户开放 `READ_ACP`：
`GET /?acl` 无需任何凭据即返回完整 `<AccessControlPolicy>`。对象读取、桶列举、写入三条都被拒，因此
影响仅限「访问控制配置泄露」（low），不构成数据泄露或篡改。

## 前置条件
- 能直连 `image.<apex>:443`（本机有系统代理一律 `--noproxy '*'`）。
- 零 AWS 凭据、零 Cookie、零签名 URL。
- 出口被 Akamai 临时挡（403 + 约 1334B 维护页）时换另一个出口；本例 IPv4 被挡，改用本机 IPv6 直连到达源站。

## 一、主判据：匿名读桶 ACL

```bash
UA="${ARTEX_UA:-Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0 Safari/537.36}"
curl -sS -i --noproxy '*' -A "$UA" 'https://image.offgamers.com/?acl'
```

实测响应（2026-11-18 12:12 UTC）：

```http
HTTP/2 200
content-type: application/xml
content-length: 1706
x-amz-request-id: XMKSKP7JX0AJ1S6V
```

```xml
<?xml version="1.0" encoding="UTF-8"?>
<AccessControlPolicy xmlns="http://s3.amazonaws.com/doc/2006-03-01/">
  <Owner><ID>6e7d639570e8f16458025318f3fb970158b0ff679665d0f42bd30dbeca5230ca</ID></Owner>
  <AccessControlList>
    <Grant>
      <Grantee xsi:type="Group"><URI>http://acs.amazonaws.com/groups/global/AllUsers</URI></Grantee>
      <Permission>READ_ACP</Permission>
    </Grant>
    <!-- Owner: READ / WRITE / READ_ACP / WRITE_ACP（FULL_CONTROL 族）
         LogDelivery: READ / WRITE（桶开启过 S3 访问日志投递） -->
  </AccessControlList>
</AccessControlPolicy>
```

成立判据三件套：
1. HTTP 200；
2. `Content-Type: application/xml` 且正文为 `<AccessControlPolicy>`；
3. `<Grantee xsi:type="Group">` 的 URI 为 `http://acs.amazonaws.com/groups/global/AllUsers`，其
   `<Permission>` 至少含 `READ_ACP`。

## 二、桶级能力边界对照（必须同一时刻做）

| 请求 | 实测结果 | 含义 |
|---|---|---|
| `GET /?acl` | 200 / application/xml / 1706B | ACL 元数据匿名可读 |
| `GET /` | 403 / 243B `<Code>AccessDenied</Code>` | 匿名对象读被 S3 拒绝，不是公开可读桶 |
| `GET /?list-type=2` | 403 / 263B `AccessDenied` | 桶列举被拒，无法枚举对象键 |
| `PUT /zzq-canary-7f3a.txt` | 501 / text/html `Unsupported Request` | Akamai 边缘不转发 PUT，匿名写/上传不成立 |

判读：**ACL 可读 ≠ 桶可列/可读/可写**。`AllUsers` 只拿到 `READ_ACP`，READ/WRITE 只授予 Owner 与
LogDelivery；写面在 CDN 边缘即被 501 截断，连 S3 的 `AccessDenied` 都到不了。

## 三、这条的实际价值
- 泄露的 **Owner Canonical ID** 是 AWS 账号级稳定指纹。拿它对同账号下其它候选桶发 `?acl` / `HEAD`
  对象，比较 Owner ID 是否一致，可把散落的 bucket 归并到同一个 AWS 账号资产画像（同账号桶常共用
  一套 IAM 与上传策略），一旦其中某个桶放开 ListBucket/WRITE，价值立刻上一个量级。
- `LogDelivery` 的 READ/WRITE 授权项说明该桶配置过 S3 访问日志投递，可顺带推出日志桶关系。
- 升级条件：`?acl` 中 AllUsers 出现 `WRITE`/`FULL_CONTROL`，或 `GET /?policy` 回 200 且
  `Principal: "*"` 的 Action 含 `s3:PutObject` / `s3:ListBucket` → 改走 unauthorized 方向。

## 四、失败/误判的常见原因
1. 走系统代理 → 拿到代理错误页或别的边缘节点，`?acl` 既不 200 也不 403。加 `--noproxy '*'`。
2. 桶名或 CDN 域名拼错 → 404 `NoSuchBucket`，被误读成"权限拒绝"。
3. 出口被 Akamai 挡 → 403 + 约 1334B 维护页（与 S3 的 243B `AccessDenied` 大小/正文不同，注意区分），
   换出口 IP 族（本例 IPv4 → IPv6）重试。
4. CloudFront/Akamai 前置时，直接打 `bucket.s3.<region>.amazonaws.com` 与打 CDN 域名是两套判定，
   CDN 返回 200 不代表桶 ACL 开放。
5. 只测 `?acl` 就下"桶可接管"结论 —— 必须补 `GET /`、`?list-type=2`、`PUT` 三条对照。

## 五、证据
- 时间：2026-11-18 12:12 UTC（ARTEX task#7，finding_id=125）。
- 命令：`curl -6 --interface <本机 IPv6> -A "$ARTEX_UA" 'https://image.offgamers.com/?acl'`。
- 复现：本机 IPv6 源与平台默认代理出口各做一次，`?acl` 均 200 / 1706B；三组阴性对照结果一致。
- 定级：low（仅 ACL 元数据 + canonical ID 泄露，桶不可列/不可读/不可写）。