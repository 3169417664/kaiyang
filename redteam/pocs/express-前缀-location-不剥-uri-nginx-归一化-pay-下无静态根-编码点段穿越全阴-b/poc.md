# 结论（负面情报，勿重复走）

目标：Express 应用挂在 nginx 前缀 location（如 `location /pay { proxy_pass http://127.0.0.1:PORT; }`，不带尾斜杠因而 URI 不剥离），尝试从 `/pay` 下读 Node 应用目录的 `.env` / `package.json` / 源码。

## 判据口径（可跨靶标复用）
三类响应必须先分清，混淆会得出完全相反的结论：
| 形态 | 含义 |
|---|---|
| 548B `text/html` + `<hr><center>nginx</center>` | nginx 层未转发 / 归一化后脱离该 location（**阴性：没进 Node**） |
| 21B `{"error":"not found"}` + `application/json` + 应用安全头 | **已进 Node**，但应用路由没匹配（**阴性：Node 无此静态/文件中间件**） |
| 200 且长度异于已知页面 | 命中，取前 2000 字节判内容 |

## 实测结果（bitiantian.xyz 2026-11-12）
- 直读：`/pay/.env`、`/pay/package.json`、`/pay/app.js`、`/pay/server.js` → **全 404/21B，md5 与随机不存在路径逐字节一致** → Express 未挂 `express.static` 于该前缀（否则至少出现 403/500/200 差异）。
- 编码点段：`/pay/%2e%2e/.env`、`/pay/..%2f.env`、`/pay/%2e%2e/package.json`、`/pay/%2e%2e%2fpackage.json` → **全 404/548B nginx 页** → `%2e%2e` 被 nginx 解开后立即触发 URI 归一化，路径被重写成 `/` 下从而**脱离** `location /pay`，落进 vhost catch-all 404。`..%2f` 的 `%2f` 让 nginx 识别不出点段、整段保留，同样 548B，说明该 location 无 alias/root 静态映射。
- 双重编码：`/pay/%252e%252e/.env` → **404/21B**（到 Node 但 Express 只做一次 decodeURIComponent，不把 `%2e%2e` 当点段）→ 二次解码穿越不成立。

## 复用建议
1. 遇到「前缀 location 进 Node」的站，先打两发定性质：`/<prefix>/<随机词>`（21B=进 Node；548B=未进）与 `/<prefix>/package.json`（21B=无静态中间件，到此即可收手，不必再刷变体）。
2. `%2e%2e` 类变体在 nginx 面前几乎必死（会归一化并脱离 location），真正值得试的是 `%252e%252e`（打 Node 二次解码）与 `..%2f`/`..%5c`（打 nginx 不解码 + 后端不解码的夹缝）；本案两者都阴。
3. 连接层 `TLS connect error: unexpected eof while reading` 是抖动，与路由存在性无关；遇到要在同参数上加 `--http1.1` 单发重测后才能定性，否则只能记「未测」。
4. `--path-as-is` 必须加，否则 curl 会自行归一化，把 548B 打成 21B 而误判为「已进 Node」。