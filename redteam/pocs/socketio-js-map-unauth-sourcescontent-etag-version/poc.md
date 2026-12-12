# socket.io 客户端 sourcemap 未鉴权整份下载（同源 .js.map + sourcesContent + ETag 直出精确版本）

## 前置
- 目标是自托管 socket.io 的站点，浏览器端脚本固定走 `/socket.io/socket.io.js`；前置 nginx 或 CDN 把它当静态文件伺服。
- 零账号 / 零 Cookie / 零 Token。
- **必须直连**：`curl --noproxy '*' --http1.1`（平台 mitm 代理对该类域常 TLS 握手异常 → 000 假阴性）。

## 1) 一击定型（主判据）
```
curl -sS -k -m 30 --noproxy '*' --http1.1 -A "$UA" \
  -D map.hdr -o map.body -w '%{http_code}|%{size_download}\n' \
  "https://<chat-host>/socket.io/socket.io.js.map?cb=$(date +%s)"
```
判据四件套（缺一别下结论）：
- `200` + 大体积（实例 307890B）
- `Content-Type: application/json; charset=utf-8`
- `ETag: W/"4.8.1"` 或 `ETag: "4.8.1"` —— **服务端精确版本被当 ETag 直接回吐**，这是最省事的一手版本指纹
- 正文 `json.loads` 通过，`file=socket.io.js`，`sources` 31 条，`sourcesContent` **每条都是完整源码文本**

第二份通常同样可读：`/socket.io/socket.io.min.js.map`（实例 200 / 196256B / sources 28 / 同样含 sourcesContent）。

## 2) 源站复核（排除 CDN 缓存伪影）
```
curl -sS -k --noproxy '*' --http1.1 --resolve <chat-host>:443:<ORIGIN_IP> \
  -D hdr -o src.map "https://<chat-host>/socket.io/socket.io.js.map"
```
判据：`Server: nginx`、同体积、`sha256` 与 CDN 侧**逐字节相同**；多源站 IP 之间也逐字节相同 ⇒ 是构建产物没清理，不是边缘缓存残留。

## 3) 版本直读（比下载 map 更省，可与 map 互相印证）
`GET /socket.io/socket.io.js` → 200，首行注释 `* Socket.IO v4.8.1`，响应头 `etag: W/"4.8.1"`；map 的 ETag 亦为 `"4.8.1"`。
拿到精确版本即可对依赖链 CVE 修补线做映射（4.8.1 高于 CVE-2022-2421 的 <4.2.1、CVE-2023-32695 的 <4.2.3、CVE-2024-38355 的 <4.6.2，均不可用）。

## 4) 阴性对照矩阵（必跑，否则「所有 /socket.io/ 路径都 200」排除不掉）
| 请求 | 响应 | 读法 |
|---|---|---|
| `GET /socket.io/zzqrand<rand>?EIO=4&transport=polling` | 400 / 40B | transport 层固定文案 |
| `/socket.io/../`、`/socket.io/%2e%2e`、`/socket.io//`、`.JS` 大写、`.json`、尾随点、控制字符变体 | **全 400 / 40B 且同一 sha** | 归一化后无穿越、无目录列举 |
| `GET /socket.io/` 及大小写变体 | 404 / 14B | 无目录索引 |
| 随机 sid `?EIO=4&transport=polling` | 400 / 41B `{"code":1,"message":"Session ID unknown"}` | 引擎层语义可分 |

三族响应体积/文案互不同形 ⇒ `.map` 是唯一被当静态文件直服的对象，不存在目录列举或穿越到源码/配置。

## 5) 影响边界（本类发现通常只能定 low，不要抬高）
- **内容性质**：`sources` 是 `socket.io-client / socket.io-parser / engine.io-client / engine.io-parser / socket.io-component-emitter` —— 纯第三方客户端库。
- **入库前必须做关键词普查并写进结论**：业务标识（客户名/chatId）、`token/secret/apiKey/accessKey`、内部域名、内网地址命中数。实例结论是全 0（`password` 仅出现在 url 解析器字段名列表，`http://` 仅出现在 stackoverflow 历史注释）。
- 不含服务端源码、不含凭据、不含业务路由契约 ⇒ 这不是「源码泄露」，只能算**构建产物暴露 + 版本指纹**。
- 真实价值：省掉一轮版本探测；拿到 EIO 协议完整实现（编码/重连/心跳）便于写精确客户端或做协议 fuzz。
- 不要因此声称能打服务端：附件/占位符解析面（CVE-2022-2421 型）需版本 < 4.2.1 才可能成立，版本对不上直接判死。

## 失败时的常见原因
- `000` / TLS EOF：走了代理。加 `--noproxy '*'`，或直接 `--resolve` 钉源站 IP。
- `404`：路径猜错。先 `GET /socket.io/socket.io.js` 确认库存在，再取其尾部 `sourceMappingURL` 的真实文件名（有的构建只出 `.js`）。
- `200` 但无 `sourcesContent`：构建关了 devtool，只剩 `sources`/`mappings` —— 版本仍可从 ETag 拿，其余价值归零。
- `200` 但 body 是 HTML（SPA 兜底页）：该前缀被前端路由接管，用 `-D` 看 `Content-Type` 判伪。
- 源站与 CDN 体积/sha 不一致：说明边缘改写过（压缩/注入），以源站为准，别把 CDN 改写当漏洞。