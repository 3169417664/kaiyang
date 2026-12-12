## 结论（阴性，已线上实测）
- xy8（216.250.97.6）**不存在** bmw PHP 家族的服务端转接/回源头：`/m/gamerelay`（含 `?url=`）、`/entrance/redirect/mobile/game/N`、`/entrance/api`、`/Mobile/Redirect/game/N` 全部 `404 Not Found, Content-Length: 0`（nginx/1.18.0），与随机名 `/m/zzqnosuch_<rand>` 逐字节同形。
- `/Home/RedirectLink` 存在但**鉴权前置**：`?LotteryType=HK6`、`?LotteryType=1'`、24 字符随机串均 `302 Location: /?ReturnUrl=/Home/RedirectLink`，Location 不可控 → 无开放重定向。
- 例外异常（inferred，未证 SSRF）：`LotteryType` 为 URL 形态时（`http://127.0.0.1:55555/`、`//evil.example`、`http://127.0.0.1:80/`、`http://10.0.0.1:80/`）在鉴权前挂起 ≥30–45s，两出口可复现；但 127.0.0.1:80（宿主开放）与 10.0.0.1:80（黑洞）无差异，不能证明真的发起连接，更像是内容型 tarpit/WAF 或阻塞式前处理。
- 上传口：`POST /Mobile/Common/Upload`、`POST /Mobile/File/Upload`（空 multipart 无文件）均 404/0 → 路由不存在。

## 可复用方法学（重要）
经住宅 SOCKS 打该 vhost 时，curl 默认 keep-alive 会让部分 GET 卡满 `--max-time`（与目标无关）。同一 URL 用 `HEAD` 或加 `-H 'Connection: close'` 1–16s 即回真实状态码。**历史上把这种 000 当「应用挂起 / 端口过滤」的判定需复核**（本例 /entrance/api、/Mobile/File/Upload 均由 000 定音为 404）。

## 出口池实况（2026-11-16 15:2x–15:4xZ）
- 可用：socks4://202.178.114.61:4145、socks4://49.229.36.171:4153、socks4://14.241.242.177:1080（均 GET /Member/Login → 200/7024B）
- 不可用：124.105.55.176:30906 / 1.179.172.45:31225 / 119.93.82.236:1080 / 103.182.22.187:9000 → 000；36.37.244.41:5678 → 403/10990（内存 IP 黑名单）；159.192.121.240:4145 → 403/10993（geo 拒）
- 同一出口对 `/Home/RedirectLink?LotteryType=HK6` 偶发 403/11609（该出口被 geo 判），换出口即 302 —— 出口侧伪影，勿当应用行为。