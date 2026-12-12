## 适用条件
前端 bundle / 旧部署静态 chunk / 配置文件中出现 AIza 开头的 Google API key。此类 key 设计上可公开，单凭「硬编码」不构成漏洞；必须证明它增加了可达能力（可调的付费 API + 无应用限制）。

## 只读验证序列（全部 GET/POST，不写数据、不建资源）

### 0. 环境坑
本平台代理对 h2 ALPN 会 EOF：curl 不加 --http1.1 时 http=000，容易被误判成 key 失效或被封。先加 --http1.1 重试。

### 1. 验活 + Referrer 限制
```
curl -sk --http1.1 -o m.png -w '%{http_code} %{content_type} %{size_download}\n' \
  -H 'Referer: https://evil.example/' \
  'https://maps.googleapis.com/maps/api/staticmap?center=39.9042,116.4074&zoom=12&size=400x300&key=K'
```
200 image/png + 文件为真实 PNG = key 有效；第三方 Referer 仍 200 = 无 referrer 限制。

### 2. 项目号
```
curl -sk --http1.1 'https://generativelanguage.googleapis.com/v1beta/models?key=K'
```
403 → details[].metadata.consumer = projects/<N>。

### 3. 白名单测绘矩阵
| 端点 | 200 正常 | REQUEST_DENIED not activated | API_KEY_SERVICE_BLOCKED | ACCESS_DENIED |
|---|---|---|---|---|
| maps/api/staticmap | key 放行 | 项目未启用 | key 白名单拦截 | — |
| maps/api/js | 同上 | 同上 | 同上 | — |
| maps/api/geocode|json / timezone / elevation / streetview/metadata | — | 项目未启用 | — | — |
| maps/api/place|directions|distancematrix (legacy) | — | legacy not enabled | — | — |
| www.google.com/maps/embed/v1/place | — | — | 「not authorized to use this service」 | — |
| tile.googleapis.com/v1/createSession | — | — | — | 服务不可用 |
| generativelanguage / youtube / books / identitytoolkit / translate | — | — | key 白名单拦截 | — |

### 4. 影响分级
- 仅 Static Maps / Maps JS + 无 Referrer 限制：配额盗用与账单转嫁（Static Maps $2/1000，$200/月免费额度），medium。
- generativelanguage 返回 200：可直接消耗 Gemini 额度，upgrade。
- Map Tiles / 3D Tiles 放行：单瓦片计费高，账单放大能力显著，upgrade。
- 任何情况都拿不到用户数据/会话，不要往账号接管方向写。

## 判据与坑
- key 有效 ≠ 项目启用该 API；Google 的两种拒绝语义要分清：REQUEST_DENIED=项目未启用，API_KEY_SERVICE_BLOCKED=key 限制。
- 不要为了「测配额」大量刷请求，会真的产生费用；单次验活足够。
- 线上构建与旧部署可能不同：`?dpl=` 旧快照常仍可访问，key 可能只留在旧 chunk 里。