# Cloudflare R2 公共桶自定义域：匿名 GetObject + CORS 全放行（无 ListBucket）

## 0. 适用前提

- 目标是挂在 Cloudflare 上的图片/静态资源域名（含 img. / static. / cdn. 前缀居多），平台前端 bundle、页面 href、客服消息里引用了它的对象 URL。
- 无需任何凭据 / Cookie / Authorization / 签名。
- 本机若挂系统代理、Clash/fake-ip，**必须** `curl --noproxy '*'`（或 requests `trust_env=False`），否则代理页/CF 挑战页会造出假 200 / 假 404，是该类目标最常见的误判来源。

## 1. 判型：这个域是不是 R2 公共桶自定义域（一发定性）

```bash
curl -sk --noproxy '*' -A "<Chrome UA>" -D - -o r2.html "https://<R2_CUSTOM_HOST>/"
head -c 400 r2.html
```

命中判据（全部出现才算）：
- `HTTP/2 404`
- 响应头 `server: cloudflare`、`vary: Authorization`、`access-control-allow-origin: *`
- 正文为 R2 官方 Not Found 页，含字符串 `Is this your bucket?` 与链接 `developers.cloudflare.com/r2/data-access/public-buckets/`

## 2. 判桶级列举：不可用（这是与 S3/OSS 的关键差异）

```bash
curl -sk --noproxy '*' -o l.xml -w '%{http_code} %{size_download}\n' \
  "https://<R2_CUSTOM_HOST>/?list-type=2"
grep -c 'ListBucketResult' l.xml
```

判据：返回的仍是同一张 HTML 404 页（约 27KB），**不含** `<ListBucketResult>` XML。
结论：R2 自定义域不对外提供 ListBucket，不能用 S3 列举参数枚举桶内容。
（对照：`<bucket>.r2.dev` 形式的公共开发域行为不同，通常允许列举；遇到 r2.dev 需单独判。）

## 3. 证对象级匿名可读（核心证据，最小回证）

对象键来源：目标前端 chunk（如 `8395.fdfb42f3.js`）里的图片 URL、页面 `<img src>`、CSS `url()`、客服消息中的图片地址、导出报表链接。键形态通常是 `<分区目录>/<uuid>.<ext>`。

```bash
curl -sk --noproxy '*' -A "<Chrome UA>" \
  -H 'Range: bytes=0-1023' \
  -D - -o o.bin \
  "https://<R2_CUSTOM_HOST>/<prefix>/<uuid>.png"
xxd -l 16 o.bin
```

命中判据：
- `HTTP/2 200` 或 `206`
- `content-type:` 与实际文件类型一致（image/png、image/jpeg、application/pdf …）
- `content-range: bytes 0-1023/<total>`（总长度合理，说明是完整对象而非错误页）
- `etag: "<md5>"`、`last-modified`、`cf-cache-status: HIT|MISS`
- 首字节为对应文件魔数（PNG：`89 50 4e 47 0d 0a 1a 0a`）

## 4. 证 CORS 全放行

```bash
curl -sk --noproxy '*' -H 'Origin: https://evil.example' -H 'Range: bytes=0-15' -D - -o /dev/null \
  "https://<R2_CUSTOM_HOST>/<prefix>/<uuid>.png" | grep -i access-control
```

判据：响应含 `access-control-allow-origin: *`（对任意 Origin 均反射/固定为 `*`）。
意义：第三方页面可在浏览器内直接 fetch 这些对象（凭据无关），便于把已知键的素材拼装、外带。

## 5. 阴性对照与误判排除

- **随机键对照**：`GET /<prefix>/00000000-0000-0000-0000-000000000000.png` → 仍返回同一张 27KB 的 R2 404 页。
  ⇒ R2 自定义域上「键不存在」和「对象私有」**返回同一个 404 页**，不能凭 404 判定对象私有；只有真实键拿到 206/200 + 正确 content-type 才算匿名可读成立。
- **别把根 404 当目录不存在**：R2 自定义域根路径本来就不列目录，404 是正常语义。
- **别把代理页当目标**：200 但 body 是 HTML 登录/错误页、没有 content-range/etag ⇒ 大概率走了代理。

## 6. 影响面评估与边界（避免夸大）

成立的部分：
- 任意已知/可猜对象键 → 匿名下载（含跨域）。
- 若素材中含用户上传内容（身份证、银行卡、充值凭证、聊天图片），可被第三方获取，按内容定级。

不成立/未观察到的部分（不要写进报告）：
- 桶级列举（ListBucket）不可用，不能声称"整桶可枚举"。
- 键由 UUID 与月份/业务分区构成，熵高，通常不可爆破。
- 本类域名多只承载活动图 / 静态图片；是否含 PII 需按实际取回的对象判定，不能想当然。

## 7. 修复建议

- 该自定义域不再绑定 public bucket，或桶改为私有 + 签发短期 presigned URL。
- 若必须公开，限定 CORS 允许来源（不要 `*`），并把用户上传内容放到私有桶。