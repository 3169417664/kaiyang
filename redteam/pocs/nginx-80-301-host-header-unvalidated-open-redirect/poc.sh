# nginx 80→443 跳转无条件信任 Host 头 → 任意域开放重定向

## 0. 一句话原理

做 HTTP→HTTPS 归一化跳转的 nginx server 块，常见写法是

```nginx
server {
    listen 80 default_server;
    return 301 https://$host$request_uri;   # 或 rewrite ^ https://$host$request_uri permanent;
}
```

`$host` 直接取自客户端请求的 Host 头，**没有 server_name 白名单、没有 301 回跳到固定域名**。
于是任意 Host 都会被原样拼进 `Location`，形成开放重定向（Open Redirect / Host Header Injection）。
攻击面在**无证书、无鉴权的 80 端口**，受害者只需访问 `http://<目标IP>/<path>` 就会被跳到任意 HTTPS 域。

## 1. 前置条件

- 目标 80 端口公网开放，且该 server 块做 80→443 跳转
- 零凭据、零账号，不需要任何 Cookie / Token
- 执行端 `curl` 必须 `--noproxy '*'` 直连（走平台 mitm/本地代理会改写 Host 与响应，是最常见的假阴性来源）
- 用**裸 IP + 自定义 Host** 打，避免 DNS/CDN 把 Host 归一化掉；若目标在 CDN 后面，需先确认打的是源站

## 2. 复现步骤（4 条命令出结论）

```bash
IP=<ORIGIN_IP>

# ① 基线：正常 Host，确认跳转目标就是站点自身（说明 Location 由 Host 派生）
curl -sS --noproxy '*' -m 10 -D - -o /dev/null -H "Host: <真实域名>" "http://$IP/"

# ② 主判据：注入任意 Host，看 Location 是否原样回显
curl -sS --noproxy '*' -m 10 -D - -o /dev/null -H "Host: evil.com" "http://$IP/"

# ③ 路径拼接：证明不止根路径，原路径 + 查询串被完整带到攻击者域
curl -sS --noproxy '*' -m 10 -D - -o /dev/null \
     -H "Host: evil.com" "http://$IP/some/deep/path?x=1"

# ④ 多 Host 变体交叉验证（证明无白名单，不是某个域名的特例）
for h in attacker.example a.b.c.d $IP hmizh.com; do
  printf '%-20s ' "$h"
  curl -sS --noproxy '*' -m 8 -o /dev/null -w 'HTTP=%{http_code} Location=%{redirect_url}\n' \
       -H "Host: $h" "http://$IP/"
done
```

顺手做的两个对照（区分「只有 80 跳转块有问题」还是「整机 Host 校验都缺」）：

```bash
# 443 对照：同 IP 的 HTTPS 是否随 Host 变化（正常应有的表现：不变化）
for h in <真实域名> evil.com; do
  printf '%-12s ' "$h"
  curl -sS -k --noproxy '*' -m 10 -o /dev/null -w 'HTTP=%{http_code} size=%{size_download}\n' \
       -H "Host: $h" "https://$IP/"
done

# X-Forwarded-Host 是否也生效（多数 nginx `$host` 写法不采信，作旁证）
curl -sS --noproxy '*' -m 8 -o /dev/null -w 'Location=%{redirect_url}\n' \
     -H "Host: <真实域名>" -H "X-Forwarded-Host: evil2.com" "http://$IP/"
```

## 3. 判据（三条同时成立才算数）

| # | 观察项 | 期望（成立时） |
|---|---|---|
| 1 | 正常 Host 的 301 | `Location: https://<真实域名><path>`，与请求 Host 一致 |
| 2 | 注入 Host 的 301 | `Location: https://evil.com/` —— **逐字回显攻击者域名**，状态码 301/302/307/308 任一 |
| 3 | 深层路径 | `Location: https://evil.com/some/deep/path?x=1` —— 路径与查询串完整拼接到攻击者域 |
| 4 | ≥3 个互不相同的任意域名 | 全部原样回显（排除「恰好配了这一个别名」） |
| 5 | 443 对照 | 同 IP 的 HTTPS 响应不随 Host 变化（证明缺陷定位在 80 跳转 server 块，而非全站） |

**证伪条件**：任一 Host 值返回固定站点域名（`Location: https://<真实域名>/`）而非回显该 Host → 本条不成立。

## 4. 影响与定级

- **medium**：纯跳转，不取得数据、不取得执行能力。
- 实际利用：
  1. **钓鱼首跳**：`http://<目标IP>/<path>` 在受害者眼里域名/IP 属于目标方，301 后落到攻击者 HTTPS 站点，可用于仿冒登录页引流；若目标站有一定知名度，可信度更高。
  2. **缓存投毒**：若 80 端口前面存在缓存层/CDN 且缓存键不含 Host（或缓存了 301），可让正常用户被缓存命中跳到攻击者域。实测本例 80 端口响应头无 `Cache-Control`/`Age`/`CF-*`，**本级无缓存层**，故只记「缓存投毒面存在，未实证」。
  3. 部分邮件网关/SSRF 校验器会跟随跳转，可作为 SSRF 的跳板原语。
- 不做的事：不投递钓鱼页、不实际利用，仅证明跳转可控。

## 5. 失败原因速查（都是假阴性）

| 现象 | 原因 | 处理 |
|---|---|---|
| `Location: https://<真实域名>/` 恒定 | 跳转写死了 `return 301 https://example.com$request_uri`（未用 `$host`） | 真没有，放弃该点 |
| curl 返回 000 / 连接被重置 | 走了本地/平台代理，或目标对出口 IP 有封禁 | 加 `--noproxy '*'`；换出口重试 |
| 请求被 302 到 CDN 边缘站 | 打的是 CDN 而不是源站，边缘把 Host 归一化了 | 用 `--resolve`/裸 IP 钉住源站；先确认 A 记录与证书 CN |
| 只有 443 有响应，80 不通 | 服务未监听 80 或防火墙拦截 | 本条不适用（无 80 跳转块） |
| 注入 Host 得到 400 Bad Request | nginx 对畸形 Host（如下划线、尾点、空 Host）直接拒绝 —— 这本身仍是「Host 参与校验」的旁证 | 换合法域名形态的 Host（`attacker.example`）再打，不要用 `bad_host_!!` 类畸形值判死 |
| Host 带端口时 Location 丢掉端口 | nginx `$host` 天然去端口（`$http_host` 才保留） | 正常现象，不影响结论；记录时说明 |
| 打域名而非 IP | DNS 解析可能落到 CDN，Host 被边缘重写 | 一律 `http://<IP>/` + 手工 `-H "Host: ..."` |

## 6. 顺带能一起收的指纹

- `Server` 头是否带版本（`server_tokens off` 是否只对业务 vhost 生效）→ 见 kb#27594 同族手法
- 80 端口是否存在默认站欢迎页 / `stub_status` / 50x 页
- 该 IP 上还有哪些 vhost（把候选域名逐个当 Host 打 80 与 443，比对状态码/字节数）
- 301 响应是否带 `HSTS`（本例带 `max-age=31536000`，说明 443 侧配了 HSTS，但 80 首跳本身仍可被滥用）

## 7. 修复建议（交付用）

```nginx
# 方案 A：只对已知 server_name 跳转，其余 default_server 直接 444/close
server {
    listen 80 default_server;
    server_name _;
    return 444;
}
server {
    listen 80;
    server_name example.com www.example.com;
    return 301 https://example.com$request_uri;   # 写死目标域，不用 $host
}
```