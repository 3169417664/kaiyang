实测矩阵（2026-11-12，全任务经 14 个已验真 HTTP 出口，间隔 2-3s）：

1) 匿名读（正向）
GET /v1/media/16921ff0f38dc06cf35e658498505ffd38bd8783396f465b6dc3be8b8dc8ea86.png
→ 200 image/png 17378B md5=b0a75b53878e3ffcd83c1af5d31f35e9
GET 全 0 ID → 404 172B {"error":{"code":"task_not_found",...}}
Range: bytes=0-15 → 206 16B
X-Content-Type-Options: nosniff
带 Origin: https://evil.example → 200 且 Access-Control-Allow-Origin: *

2) 路径穿越（全阴性）
/v1/media/../../../../etc/passwd（原样）→ 代理超时/未达
/v1/media/..%2f..%2f..%2f..%2fetc%2fpasswd → nginx 400/150B
/v1/media/%2e%2e%2f%2e%2e%2f%2e%2e%2fetc%2fpasswd → nginx 400/150B
/v1/media/....//....//....//etc/passwd → 404 {"message":"Invalid URL (GET ...)"}
/v1/media//etc/passwd、/%2fetc%2fpasswd → 404 Invalid URL
已知ID + /../../../../etc/passwd → nginx 400
%00 截断 → nginx 400

3) 扩展名/MIME（全阴性）
同一 ID 换 .html/.svg/.js/.txt/.php/.json/无扩展名 → 全部 404 task_not_found
→ 存储键 = ID + 真实后缀，不能靠请求后缀改变 Content-Type

4) 写/删方法（全阴性）
匿名 PUT/POST/PATCH/DELETE /v1/media/<id>.png → 404 Invalid URL（方法未注册）
之后 GET 仍 200 原字节（未覆盖未删除）

5) 上传面（需授权，无法未授权投递）
匿名 POST /v1/media (multipart file=PNG) → 401 {"code":"authentication_error","message":"Invalid token"}
带 sk-6JJq9J1qb714bjjlUYSm0UfkI8jQU6w2LB7afzTanazMQmqR → 200 {"expires_at":1794565222,"url":"https://www.v6k.top/v1/media/d02357cee726f490e765759c20257d013ab31c7acde418fe95f719b836ca451b.png"}
带 sk-VCF1B8rD7qURF8GdxHqaSCm9JhaQ2rI9mbI8riwg2PvxGfjV → 200 同类回显
SVG（image/svg+xml）→ 400 reference_format_invalid（允许格式：PNG/JPEG/WebP/GIF/MP4/WebM/MP3/M4A/AAC/FLAC/OGG/WAV）
HTML/text/html → 400 reference_format_invalid
PNG 内容 + filename=x.html → 200 但 url 后缀仍 .png（按真实格式定后缀）
filename=../../../../tmp/artex_media_probe.png → 200，url 为随机 ID .png（文件名不入路径）
字段名非 file（media）→ 400 invalid_request
同文件重复上传两次 → 两个不同 ID（d02357… / db31bc…），非内容寻址

6) ID 生成
上传 tiny.png（sha256 b4fb98390ce0c3a0b5573132caf5dc3afb24dff8a09207f099125f1e2a988797）→ ID d02357cee726f490e765759c20257d013ab31c7acde418fe95f719b836ca451b，二者不等
→ 随机 32 字节 hex，不可离线枚举；GET 仅能当存在性 oracle

结论：缺鉴权成立且可匿名取回文件本体（跨主体、跨域可读），但无法升级为任意文件读、上传投递、覆盖删除或枚举存量媒体；风险面就是“持有 URL 即可读”，与 finding 6490 定性一致。