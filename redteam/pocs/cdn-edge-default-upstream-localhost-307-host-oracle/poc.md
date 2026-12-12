# CDN 边缘「未命中租户 Host」的默认落地：307 → `http://localhost`

实例：`*.12bangkok.com`（Akamai `PWS/8.3.1.0.8` 与 ByteDance `Byte-nginx` 双家族同时存在）
来源：task#241 / finding_id=3372（verified / confirmed / low）

## 1. 现象（一条命令定性）

```bash
curl -sS -D - -o /dev/null "https://nosuchhost123.<domain>/?_r=$RANDOM"
```

命中：

```http
HTTP/2 307
location: http://localhost
server: PWS/8.3.1.0.8            # 或 server: Byte-nginx
via: 1.1 VM-YUL-01v4O63:3 (W)     # 或 cache01.oversea-US-SJC3,cache03.oversea-US-SJ…
content-length: 0
```

同一个泛解析域名下，**不存在的随机子域与真实业务主机（本例 smart. / star.）都命中同一条 307**。

## 2. 判据链（四条都做完才能下结论）

| # | 检查 | 结果 | 含义 |
|---|---|---|---|
| 1 | 同一 URL 换出口地域（欧洲直连 7 个边缘 × 4 路径 = 28 次） | 28/28 为 `301 → https://www.<另一域>`，size=0 | 307 分支**由 POP 决定**，不是全局稳定行为 |
| 2 | US/CA 出口连发 12 次 | 10 次 307 `http://localhost`，1 次 301，1 次 000（累计 14/17） | 高复现率；两个 CDN 家族都有 |
| 3 | Location 可控性矩阵 | Host 大小写/端口/尾点；路径 `//evil`、`/%2F%2Fevil`、`/\evil`、`/..//evil`、`/@evil`；`X-Forwarded-Host`、`X-Forwarded-Proto`、`Forwarded`、`X-Forwarded-Server`、`X-Original-Host`、`X-Host`；方法 GET/POST/PUT/DELETE/OPTIONS/HEAD | **全部仍 307 `http://localhost`**（TRACE→405）⇒ 不是开放重定向 |
| 4 | 是否打到默认 upstream 的真实内容 | `/nginx_status` `/status` `/health` `/healthz` `/actuator/health` `/server-status` `/origin` `/default` `/.well-known/security.txt` `/robots.txt` `/favicon.ico` `/index.html` | 全 301 size=0（`/server-status` 403 size=0）⇒ 只拿到重定向，未读到任何内容 |

## 3. 关键排除项：别把 CDN 拒绝页当成源站

```
Host: localhost / 127.0.0.1  →  HTTP/1.1 403  Server: nginx  1967B
页内：x-ws-request-id: <id>_PS-AMS-04LvF160_...
      Node information: PS-AMS-04LvF160 / IP: <我方出口 IP>
      正文 "The access control configuration prevents your request at this time"
```

这是 Akamai 自身拒绝页模板（节点名 + 访问者出口 IP），**不是**源站 nginx。看到 `Server: nginx` + 403 时先读页内 `x-ws-request-id`。

## 4. 怎么用它（真正的价值：边缘配置判据）

对任意泛解析站群，用它快速区分「子域真的存在」与「CDN 兜底」：

| 回显 | 判读 |
|---|---|
| `307 location: http://localhost` | 该 POP 上未命中租户配置（不等于子域不存在，可能是该 POP 未加载配置） |
| `301 → 主站/另一域` | 走了另一条默认跳转分支（常见于欧洲 POP） |
| `200 + 业务页` | Host 已配置且回源正常 |
| `403 + x-ws-request-id` | CDN 自身拦截页，与源站无关 |

**重要**：由于分支随 POP 变化，证伪"子域不存在"必须换多个出口地域交叉；单点 307 不能证明子域不存在，单点 301 也不能证明其存在。

## 5. 影响与边界（如实定级 low）

- 泄露的事实：边缘侧默认 upstream 被硬编码为指向节点本机回环 `http://localhost`（跨两个 CDN 家族的默认回源配置）。
- 不成立：开放重定向 / 钓鱼 / 凭据获取 —— `Location` 是无路径无 query 的字面量，任何输入都改不动，目标只为访问者自己的 localhost。
- 未做：未读到该 upstream 的任何内容（第 4 条判据全空）。

## 6. 失败/误判常见原因

1. **没换出口**：只用单一地域，得到 301 就以为"没有这个分支"。
2. **看到 403 `Server: nginx` 就以为摸到源站**：读页内 `x-ws-request-id` / `Node information` 确认是 CDN 拒绝页。
3. **以为可以改 Location**：路径、query、XFH 系头全无效，不要在这上面浪费轮次。
4. **把 307 当成"上游服务存在"**：content-length 恒 0，跟随后也拿不到内容。