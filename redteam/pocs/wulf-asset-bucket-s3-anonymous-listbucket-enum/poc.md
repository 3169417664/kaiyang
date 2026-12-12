# AWS S3 桶匿名 ListBucket 全量枚举对象键（POC）

## 前置条件
- 目标站点静态资源指向 AWS S3 桶端点（`*.s3.amazonaws.com` / `*.s3.<region>.amazonaws.com`）；
- 桶名可直接从页面 HTML/JS 的资源 URL、报错信息或子域（`<bucket>.s3.<region>.amazonaws.com`）提取；
- 无需任何凭据。

## 请求
```
GET /?list-type=2&max-keys=1000 HTTP/1.1
Host: wulf-asset-bucket.s3.us-east-1.amazonaws.com
```
等价命令：
```bash
curl -s "https://wulf-asset-bucket.s3.us-east-1.amazonaws.com/?list-type=2&max-keys=1000"
```
翻页：响应含 `<IsTruncated>true</IsTruncated>` 时，取 `<NextContinuationToken>` 续传
`&continuation-token=<token>`，直到列完。

## 判据（成立）
- HTTP 200，返回 XML `<ListBucketResult><Name>...</Name>...<KeyCount>N</KeyCount>`；
- `<IsTruncated>true</IsTruncated>` 且 continuation-token 可用 = 全量可枚举。

## 判据（不成立/受限）
- `403 <Error><Code>AccessDenied</Code>` → 桶未开放匿名 ListBucket；
- `404 NoSuchBucket` → 桶名错或已删；
- 列举 200 但对象 GET 403 → 只开了 s3:ListBucket、GetObject 仍私有
  （此时键名清单本身仍可当敏感文件名猜测字典）。

## 本次实测结果（2026-11-05，task#35）
- 桶匿名列举成立，分页合计 250 个对象键：svg 178 / jpg 23 / png 21 / webp 21 / ico 1 / 无扩展 6；
  其中 249 个在同一品牌前缀目录下；
- 逐类检查对象均为静态营销素材/图标，未含配置、密钥或备份文件，
  故定为 low（桶策略配置缺陷，非凭证泄露）；
- 键名清单已存 s3_keys.txt 备查（未批量下载对象）。

## 后续动作
- 用键名清单做敏感文件名模式猜测（.env / backup / dump / config / id_rsa 等）；
- 对逐个键匿名 GET 验证 GetObject 是否同样公开（ListBucket 开而 GetObject 关是常见组合）。

## 常见失败原因
- 经代理出网回 CDN/边缘节点异常：加 `--noproxy '*'` 直连 S3 端点；
- 只有 ListBucket 开放：键名可列、内容 403，别误判成"能读到内容"；
- region 不对：us-east-1 之外的桶端点必须带 region 后缀，否则 301/404。