# MinIO 对象回读：response-content-type 覆盖 → 同源 HTML 渲染

## 适用面
站点把对象存储以路径式反代暴露在主域下（`/media/<bucket>/<key>`），且存在任意上传点可写入该桶。
本例：`bucket=web-images`，上传来自商城商品封面（multipart，无扩展名白名单，普通账号即可）。

## 请求与判据

```bash
U='https://<host>/media/web-images/<key>'
# 基线
curl -sk --noproxy '*' -D - -o /dev/null "$U"
#   → 200 Content-Type: application/octet-stream; X-Content-Type-Options: nosniff
# 覆盖
curl -sk --noproxy '*' -D - -o body.bin "$U?response-content-type=text/html"
#   → 200 Content-Type: text/html；body md5 与上传原字节一致
```

同源渲染验证：浏览器打开带参数的 URL，页面在主域 origin 下解析 HTML（`location.origin` == 主域）。

## 影响边界（如实收口）
- 该桶匿名可列举/可读（见 kb#29171），叠加覆盖参数 ⇒ 攻击者可在业务主域投放任意自控 HTML（钓鱼、伪造公告/客服页）。
- 若响应带 `CSP script-src 'self'` 与 `nosniff`，内联脚本不执行；要升级为可执行 XSS 需另有一个同源可上传的 `.js`（script-src 'self' 允许同源脚本）。
- 不涉及服务端文件执行：对象存储不解析 PHP/JSP，别叙述成 webshell。

## 同类历史实例
- kb#728：`/oss` 前缀反代 + `?response-content-type=image/svg+xml` 在平台主域同源渲染（另一站点）。
- 本条新增点：MinIO 明确指纹（`<ListBucketResult>` / `Owner=minio`）+ 上传点来自无后缀白名单的商城封面接口。