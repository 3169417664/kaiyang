# 精确路径 /v2 尾斜杠规范化 308：Location 逐字采用 Host 头 → 开放重定向 / Host 头注入

## 0. 一句话原理

应用对某个**精确路径**（本例 `/v2`，无尾斜杠）做「补尾斜杠」的 308 规范化跳转，Location 由请求头派生：

```
Location: http://<请求 Host>:<服务端监听端口>/v2/
```

没有 server_name / Host 白名单。攻击者只要发一个带自定义 Host 的 GET，就能让 `https://<目标>` 返回一个跳到攻击者域的 308。

## 1. 与近邻条目的区别（先读，避免重复劳动）

| 维度 | kb#27804（nginx 80→443） | 本条（应用层 /v2） |
|---|---|---|
| 触发层 | nginx 跳转 server 块 | 应用/网关的路径规范化 |
| 状态码 | 301 | **308** |
| scheme | 升到 `https://` | 沿用 `http://`（反而是降级） |
| 端口 | `$host` 天然去端口 | **服务端监听端口被自动附加**（`evil.example.com` → `evil.example.com:9170`） |
| 路径 | 原路径 + 查询串完整保留 | 固定追加 `/v2/`，原查询串不保留 |
| 方法 | 任意 | GET/POST/HEAD 308；PUT/DELETE/PATCH/OPTIONS 500 |

同类根因，但触发面与判据不同，两条可分别命中。

## 2. 前置条件

- 目标端口可达（本例 HTTPS 非标端口，证书与 IP 不匹配时必须 `-k`）
- 零凭据、零 Cookie、零 Token
- 必须 `--noproxy '*'` 直连；走代理或打 CDN 边缘时 Host 可能被归一化 → 全阴性假结论
- 用「裸 IP + 手工 Host」打，避免 DNS 把 Host 修正掉

## 3. 复现（4 步出结论）

```bash
H='https://<target>:<port>'

# ① 基线：正常 Host，Location 指向自身
curl -sS -k --noproxy '*' -D - -o /dev/null "$H/v2"

# ② 主判据：注入任意 Host
curl -sS -k --noproxy '*' -D - -o /dev/null -H 'Host: evil.example.com' "$H/v2"

# ③ 阴性对照：同 Host 下随机路径
curl -sS -k --noproxy '*' -D - -o /dev/null -H 'Host: evil.example.com' "$H/zzq9x7rand42"

# ④ 多 Host 变体 + 方法矩阵
for h in evil.example.com 127.0.0.1 localhost <目标品牌域>; do
  printf '%-22s ' "$h"
  curl -sS -k --noproxy '*' -o /dev/null -w 'HTTP=%{http_code} redirect=%{redirect_url}\n' -H "Host: $h" "$H/v2"
done
for m in GET POST HEAD PUT DELETE PATCH OPTIONS; do
  printf '%-8s ' $m
  curl -sS -k --noproxy '*' -X $m -o /dev/null -w '%{http_code} %{size_download}\n' -H 'Host: evil.example.com' "$H/v2"
done
```

## 4. 判据（三条同时成立）

| # | 观察项 | 成立时 |
|---|---|---|
| 1 | 基线 | `308` + `Location: http://<真实Host>:<port>/v2/` |
| 2 | 注入 | `308` + `Location: http://evil.example.com:<port>/v2/` —— **验证者域逐字出现** |
| 3 | 阴性对照 | 同 Host 下随机路径 `404`，字节数与站点统一 404 基线完全一致（本例 138B） |
| 4 | 多 Host | ≥3 个互异 Host 全部原样回显（排除别名特例） |

本例实测：`Content-Length: 245` 恒定；`/v2/`（带斜杠）落 `404/138B`；`PUT/DELETE/PATCH/OPTIONS` 落 `500/0B`。

## 5. 方法矩阵的额外情报

`500` 而不是 `404`，说明 `/v2` 前缀**已被后端应用接管**（不只是静态/边缘层）。这条对后续路由枚举有用：该前缀后面大概率还有可枚举的 action/资源，不要因为 GET 只回 308 就判定为死路径。

## 6. 影响与定级（low）

- 已证：跳转目标域完全由客户端 Host 决定，可用于**钓鱼首跳**（受害者看到的链接是目标 IP/域名，308 后落到验证者域）以及可信前缀的社工链。
- 未证/不成立：SSRF、Cookie 窃取、账号接管。308 响应虽同时下发 `Set-Cookie`（Secure; HttpOnly; Path=/; SameSite=Lax），但跳转是跨域，Cookie 不会随之泄漏。
- 缓存投毒只在「前置缓存层且缓存键不含 Host」时成立；本例响应无 `Age`/`CF-*`/`Cache-Control` 缓存证据，不主张。

## 7. 失败原因速查

| 现象 | 原因 / 处理 |
|---|---|
| Location 恒为固定域名 | 代码写死了目标域（不是请求 Host 派生），本条不成立，放弃 |
| 404 / 统一错误页 | 路径不是 `/v2`；`/v2/` 已被规范化后落无路由，属正常 |
| 000 / TLS 报错 | 走了本地或平台代理；加 `--noproxy '*'`，证书不匹配加 `-k` |
| Host 被改写 / 跳 CDN | 打的是 CDN 边缘而不是源站；用裸 IP 或 `--resolve` 钉源站 |
| 400 Bad Request | 畸形 Host 被中间件拒绝；换合法域名形态（`evil.example.com`），不要用下划线、空 Host、尾点判死 |
| Host 带端口时 Location 端口不对 | 端口取服务端监听口、Host 里的端口段被丢弃，属实现细节，不影响结论，记录即可 |

## 8. 纪律

只用 `.example` 保留域做验证；只发只读 GET/HEAD；不实际投递钓鱼页。