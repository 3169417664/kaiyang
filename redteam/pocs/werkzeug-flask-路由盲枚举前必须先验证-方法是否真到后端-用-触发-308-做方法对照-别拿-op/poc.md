实测样本：43.161.253.243:17955（nginx→Flask/Werkzeug）
- GET /a//b → 308 + X-Frame-Options: SAMEORIGIN + Location: https://host/a/b
- POST /a//b → 308（说明 POST 被反代）
- HEAD/OPTIONS/PUT/DELETE /a//b → HTTP/1.1 404 NOT FOUND / text/plain; charset=utf-8 / Content-Length: 0（固定层，非 Werkzeug）
- GET /nosuchdir//x → 308（证明 308 与路由无关）
- GET 任意单斜杠路径 → nginx 默认 404 页 146B（应用 404 被 proxy_intercept_errors 替换）
- POST /static/x.txt → 404/146B 而非 405（405 亦不可见或无 static 路由）
结论：该目标上 OPTIONS/405 枚举 0 信息量；1320 次 GET/POST 字典全 404/146B，入口疑为随机安全入口。