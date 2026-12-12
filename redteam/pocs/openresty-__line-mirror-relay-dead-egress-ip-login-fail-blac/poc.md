## 结论（一句话）

`/__line/<vhost>/` 镜像反代**当期不可用**，不能当作「绕过目标 geo 地区锁」的出口：
镜像宿主从本轮全部可用出口 TCP 不可达；即便可达，镜像服务器自身出口 IP 也已被上游按「登录失败次数」拉黑。

## 前置 / 适用面

- 入口：`https://<MIRROR_IP>/__line/<VHOST>/`
- 必须带 `Host: <镜像机自身业务域>`，URL 必须以 `/` 结尾（否则 openresty catch-all 回 404/0B，会误判成通道死）
- 历史上该镜像确实在服务端发上游请求，且镜像出口能过目标 geo 名单：
  - `/__line/30107071-xy8.mm555.co/` → 200 / 21109B（管理员登录页）
  - `/__line/9299967204-xy8.mm555.co/Member/Login` → 200 / 19812B（用户登录页）
- 因此它只在「镜像存活 + 镜像出口 IP 未被上游拉黑」时才可用。

## 判死流程（从外到内，前一步不过就不必往下）

### 0) 先证本机出网正常（排除本地断网 / 系统代理污染）

```bash
curl -sS --noproxy '*' -o /dev/null -w '%{http_code} %{time_total}\n' https://api.ipify.org
# 期望 200 + 某个公网 IP
```

本环境实测：`200` / `195.72.188.127` → 直连出网正常。

### 1) 镜像宿主 TCP 可达性（关键判据：超时 ≠ RST）

```bash
timeout 12 bash -c 'cat < /dev/null > /dev/tcp/<MIRROR_IP>/443'; echo rc=$?
curl -sk --noproxy '*' -o /dev/null -w '%{http_code} %{time_total}\n' https://<MIRROR_IP>/
```

- `rc=124`（12s 超时、无 RST）+ `000`/20s → 宿主层不可达，与目标侧逻辑无关
- `rc=1` / RST → 端口关闭或被 ACL 拦，同样不可用
- 本环境实测：`rc=124`，`000 / 20.0s`；80/443/8787 三个端口全超时

### 2) 镜像反代层是否活（必须带业务 Host）

```bash
curl -sk --noproxy '*' -o /dev/null -w '%{http_code} %{size_download}\n' \
  -H 'Host: <MIRROR_BUSINESS_HOST>' https://<MIRROR_IP>/__line/127.0.0.1/Home/Index
```

- `200` 且字节数与历史基线一致 → 镜像反代与上游都活着
- **无 Host 的 404/0B 不算死**，那是 catch-all 假象
- 本环境实测：连这一步也进不去（同样 000 / 20s 超时）

### 3) 我方出口链路是否整体故障（避免把「我们没通道」误判成「目标封我们」）

```bash
# 平台记录代理
curl -sS -o /dev/null -w '%{http_code}\n' https://api.ipify.org
# 实测：curl:(35) SSL routines::unexpected eof while reading → 000
# proxy_pool_control(action=rotate) → 「所有节点都不可用」

# 指定地区供应商链路（凭据已脱敏）
curl -sS -o /dev/null -w '%{http_code}\n' \
  --proxy 'http://<PROXY_USER>-region-TW-sid-<random>-t-15:<REDACTED>@<PROXY_HOST>:3010' \
  https://api.ipify.org
# 实测：curl(56) Received HTTP code 403 from proxy after CONNECT

# 住宅代理备选
curl -sS -o /dev/null -w '%{http_code}\n' --proxy 'http://<REDACTED>:8888' https://api.ipify.org
# 实测：curl(7) Connection refused (173ms)
```

### 4) 镜像出口 IP 是否已被上游按登录失败计数拉黑（历史取证）

经 `/__line/` 取回的上游页面：`403 / 23591B`，正文

> 由于多次登录失败，来自您 IP 地址的访问已被限制
> Access from your IP address has been blocked due to repeated failed login attempts

页面 `id="ipAddress"` 字段 = **镜像服务器自身出口 IP**（Country: JP）。

即：目标把「镜像机出口 IP」当成一个登录客户端在计数，失败次数攒满了 → 整个镜像出口被拉黑，不是调用方的问题
（换 sid、伪造 `X-Forwarded-For` / `CF-Connecting-IP` 全部无效，上游只认 TCP 对端）。

## 判据速查

| 现象 | 结论 |
|---|---|
| 本机 `--noproxy` 能出网，但 `<MIRROR_IP>` 全端口 rc=124 | 镜像宿主不可达 → 通道判死，先找别的出口 |
| 无 Host 打 `/__line/x` 回 404/0B | 假死，补 Host 再看 |
| 带 Host 打 `/__line/127.0.0.1/Home/Index` 回 200 | 镜像活 |
| 真实 vhost 回 403 且正文 IP == 镜像机出口 IP | 锁在镜像机出口，与本机无关 |
| 403 正文含「多次登录失败…访问已被限制」 | 镜像出口 IP 已被上游黑名单，登录类流量必死 |
| 平台代理 SSL eof + proxy_pool「所有节点不可用」 | 我方通道故障，别归因给目标 |

## 失败时的常见原因

1. **忘带 `Host` / 忘写尾斜杠** → 404/0B，被误读成「镜像已死」。
2. **把平台代理自身故障当成目标封 IP** → 先跑第 0 步和第 3 步做对照。
3. **镜像恢复了还拿它跑口令/登录** → 每次失败都累加到镜像机出口的失败计数上，越打越黑，最终连只读 GET 都被 403。
4. **以为换 sid / 伪造 XFF 能洗白** → 上游按 TCP 对端 IP 计数，头部伪造无效。

## 复用建议

- 该镜像只适合**只读 GET**（历史上的登录页探测、页面结构确认）。
- 需要登录/下注类流量时，绕开镜像：`--resolve <vhost>:443:<真源站IP>` 直连 + 选一个未被拉黑的地区出口（同一目标族里 region-TW 曾通、region-HK 403，需现场复测）。
- 本条目与「镜像活、锁在镜像机出口」的归因条目互补：那条讲怎么判活和绕行，本条讲**什么时候该放弃这条通道**。