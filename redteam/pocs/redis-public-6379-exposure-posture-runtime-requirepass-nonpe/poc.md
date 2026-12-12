# 公网暴露 Redis 6379：零凭据暴露面 + 口令持久化评估

适用场景：只有公网出口（自控 VPS/办公机），还没拿到目标主机权限，需要对一个疑似对外开放的 Redis 6379 给出可复核的结论。目标是回答三件事：

1. 6379 是否真的对互联网发布（而不是被云安全组/防火墙挡住、或被出口代理屏蔽）；
2. 认证层是否生效（`-NOAUTH` / `+PONG`）；
3. 如果认证生效，这个「有口令」是不是可靠保护（口令来源是否持久化、是否可从主机侧取得）。

> 纪律：外部阶段只发 `PING`，不 `AUTH`、不读写键、不 `CONFIG`。`-NOAUTH` 不是未授权漏洞，不要据此继续爆破或尝试写 cron。

---

## 0. 前置条件

- 任意公网主机作为探测源（自控 VPS 最佳，能排除办公网出口策略干扰）；
- 目标云安全组/ACL 可能放行 6379（这正是要验证的）；
- 不掌握任何 Redis 口令；
- 若同时拥有目标主机的读权限，可并行做第 3–4 节的内部核查，结论更硬。

---

## 1. 外部可达性探测（零凭据）

### 1.1 先建连，再发协议层字节

```python
import socket, time

ip, port = "<TARGET_IP>", 6379
s = socket.socket()
s.settimeout(5)
t0 = time.time()
rc = s.connect_ex((ip, port))          # 0 = TCP 三次握手成功
print("connect_ex", rc, f"{(time.time()-t0)*1000:.1f}ms")

if rc == 0:
    s.sendall(b"PING\r\n")             # 未发送 AUTH
    print(repr(s.recv(256)))           # +PONG\r\n 或 -NOAUTH Authentication required.
```

实测样例（本次）：
- `connect_ex` → `0`，37.6ms；
- `recv(256)` → 34 字节 `b'-NOAUTH Authentication required.\r\n'`。

### 1.2 必做对照，排除「出口被限制」造成的假阴性/假阳性

同一出口、同一时刻，访问目标主机上一个**已确认开放**的 HTTP 端口：

```bash
curl -sS -m5 -D- -o /dev/null http://<TARGET_IP>:<KNOWN_HTTP_PORT>/
```

实测样例：80/3000 均返回 `HTTP/1.1 302 Found`、`location: /auth/login?provider=basic&next=%2F`、`Server: uvicorn`。说明出口正常，6379 的握手成功不是通道假象。

### 1.3 判据

| 观察 | 结论 |
|---|---|
| `connect_ex=0` + 收到任意 RESP 数据 | 6379 对公网发布，且中间无 L4 拦截 |
| `connect_ex=0` + 超时无数据 | 可能被安全组/中间设备静默丢包，或服务 0 backlog 满；不可判「关」 |
| `connect_ex!=0`（111/超时） | 端口未发布或被拒；换源 IP 复测一次再定 |
| 回 `+PONG` | **未授权访问可直接打**，转 Redis 未授权利用链（写 cron/主从复制/模块加载等） |
| 回 `-NOAUTH Authentication required.` | 认证生效，**当前不可未授权直打**；转第 3–4 节评估保护强度 |

---

## 2. 为什么 `-NOAUTH` 仍可能是高危（风险链）

单看外部探测只能得出「有口令」。真正决定定级的是口令从哪来、能不能持久：

1. **公网暴露**：6379 经云安全组放行 + 容器 `HostPort` 发布（`HostIp` 为空即 0.0.0.0/[::]，宿主侧由 `docker-proxy` 监听 + iptables DNAT）。任何扫描器都能命中，历史上同类实例已出现多轮第三方写 cron 的痕迹（见相关条目）。
2. **口令来源弱**：本次同一实例的运行时 `requirepass` 可从 `redis-server` 进程内存中提取（内部路径已验证），说明口令没有存放在可信配置里，而是部署脚本/环境注入的运行时值；一旦有任意读权限（WebShell、phpcmd、低权限 SSRF 到本机无法直接达成，但任何主机侧文件读/进程读即可）就能拿到。
3. **无持久化**：容器内无 `redis.conf`、无 `REDIS_PASSWORD` 环境变量、无 ACL 文件、`Cmd/Entrypoint` 无 `--requirepass` ⇒ 认证只存在于运行时内存，**容器重启/重建或宿主重启后回到 0.0.0.0:6379 无口令**。

三者叠加 = 「现在是锁着的，但锁随时会消失，钥匙还放在门口」。定级应按暴露面 + 可复失守，而不是按当下是否回 `+PONG`。

---

## 3. 内部侧：确认口令是否可从运行时取得（只做定性，不落库明文）

前提：对目标主机有读权限（root 最省事；容器内或宿主侧均可）。

```bash
# 定位进程与监听面
ps -ef | grep -E '[r]edis-server'
ss -lntp | grep 6379

# 确认是否有落盘口令来源（三者全空 = 运行时下发）
docker inspect <C> --format 'Cmd={{json .Config.Cmd}} Entrypoint={{json .Config.Entrypoint}} Env={{json .Config.Env}}'
docker exec <C> sh -c 'ls -l /usr/local/etc/redis /etc/redis.conf /etc/redis 2>&1'
```

判定：
- 有 `redis.conf` / `--requirepass` / env → 口令持久化，重启后仍受保护，风险降级；
- 全无 → 口令只可能是运行时 `CONFIG SET requirepass`，重启即失效。

取运行时口令只用于验证「可否被主机侧读取」这一事实，不要在报告或知识库里保留明文；验证方式为在容器内用取到的值 `AUTH` 成功并读到预期业务键（本次为 `backup1..backup4`），随后立即丢弃。

> 注意：`CONFIG GET requirepass` 在未认证时返回 `NOAUTH`，不能当作「无口令」证据；判断无口令用 `PING`。

---

## 4. 抓包/RESP 层复核（可选，用于排除中间设备伪造响应）

若怀疑 `-NOAUTH` 来自 WAF/反代而非真实 Redis，用一条命令看服务端 banner 特征：

```bash
printf 'PING\r\n' | timeout 5 nc -v <TARGET_IP> 6379
```

真实 Redis 只回单行 `+PONG` 或 `-NOAUTH ...`，不会带 HTTP 头；若看到 `HTTP/1.1`、`Server:` 等，说明是反代/蜜罐，结论无效。

---

## 5. 失败与误判的常见原因

- **代理 CONNECT 假成功**：某些代理对任意目标端口都先回 200 建立隧道，实际后端未连。必须拿到应用层字节（`+PONG`/`-NOAUTH`）才能判开。
- **只做 `connect_ex`**：云厂商安全组可能对 SYN 回 RST 或静默丢，前者是「拒绝」，后者是「过滤」，都不同于「开放」。开放的唯一硬证据是应用层有响应。
- **无对照组**：单一目标的超时可能是本地出口问题；必须同出口访问一个已知开放端口做正对照。
- **把 `-NOAUTH` 写成未授权漏洞**：认证生效恰恰说明当前不能未授权写入。报告应写成「公网暴露 + 口令仅运行时 + 无持久化」的组合风险。
- **只在内网/容器网络探测**：内网可达不代表公网可达（本次结论必须由公网源 IP 给出）。
- **忽略 IPv6**：`[::]:6379` 也可能被安全组放行，只测 IPv4 会漏判。
- **容器重启后复测**：若复测返回 `+PONG`，说明口令已丢失，此时按未授权 Redis 处置（但需重新授权写入类操作）。

---

## 6. 与主机侧取证条目的分工

- 本文：**外部零凭据**判定「是否公网发布 / 认证是否生效 / 保护是否可持续」，适合暴露面复核和报告定级的第一段。
- 主机侧只读取证（overlay2 残留、RDB/AOF 中的 cron 载荷、docker 端口发布链）：在拿到 root/读权限后执行，回答「是否已被攻陷、是否已落宿主」。
- 两者结论要交叉：外部 `-NOAUTH` + 内部无持久化配置 = 高风险；外部 `+PONG` + 内部有第三方载荷 = 已失陷且仍可被接管。

## 7. 处置建议（需另行授权，属写操作）

- 端口不要发布到 `0.0.0.0`：改为 `127.0.0.1:6379` 或仅容器网络内可达；
- 云安全组移除 6379 公网入站，只放行必要源；
- 口令持久化：挂载 `redis.conf` 或 entrypoint 显式 `--requirepass`，并轮换已泄露口令；
- `rename-command` 禁用 `CONFIG`/`FLUSHALL`/`DEBUG`/`MODULE` 等高危命令；
- 清理后复测：外部 `PING` 应为超时/拒绝，而非 `NOAUTH`。
