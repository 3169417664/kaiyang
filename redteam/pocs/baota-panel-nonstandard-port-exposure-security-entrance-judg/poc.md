# 宝塔面板在非标准端口暴露的取证判据（安全入口启用态）

## 适用面
目标站点前置 CDN/WAF，但源站 IP 可从公网直连命中；源站在**非标准端口**（不是 8888 / 9527 / 888
这类常见值，本例是 13555）额外监听了宝塔面板的 HTTPS 管理面。零凭据即可完成"这是宝塔面板 +
它是否启用安全入口"的完整取证，是后续口令审计/服务器权限验证的前置原语。
本条四步链：**端口面权威口径 → TLS 证书链自证 → HTTP 安全入口判据 → 裸 TCP 排除**。

## 前置条件
- 已确认目标 IP 是真实源站（证书 CN/SAN + 动态接口逐字段比对 + 首页 md5，见本文末「关联条目」）
- 公网可达，零凭据、全程只读
- 必须有 `curl` / `openssl s_client` / `python3`(socket)
- **必须直连**：`curl --noproxy '*'`、`requests(trust_env=False)`。走 mitm/平台代理时该域 TLS
  常直接 EOF（curl `code=000`），会得到"端口全不通"的全阴性假结论——这是本类最常见的翻车点

---

## Step 0 端口面：只认串行建连，扫描器在本类链路上不可信

```python
#!/usr/bin/env python3
# serial_verify.py —— 候选端口串行建连复核（每个端口连 2 次确认，3s 超时，0.15s 间隔）
import socket, time

HOST  = "110.42.5.89"
PORTS = [int(x) for x in open("cand_ports.txt").read().split()]

def probe(port, timeout=3.0):
    s = socket.socket()
    s.settimeout(timeout)
    try:
        return s.connect_ex((HOST, port)) == 0      # 0 = 建连成功
    finally:
        s.close()

open_ports = []
for p in PORTS:
    if probe(p) and probe(p):                        # 两次都要通才算开放
        open_ports.append(p)
        print("OPEN", p, flush=True)
    time.sleep(0.15)

print("=== REAL OPEN (%d / %d tested) ===" % (len(open_ports), len(PORTS)))
print(open_ports)
```

本例实测结果（210 个候选端口、耗时 219.2s）：

```
=== REAL OPEN (6 / 210 tested) ===
[22, 80, 443, 888, 3306, 13555]
```

三个扫描器的失真对照（**同一时刻、同一链路**）：

| 手段 | 结果 | 判定 |
|---|---|---|
| `nmap -sS -p-` | 报 36 个 open | 漏掉实测可连的 888；其中 33 个经复核 refused ⇒ 漏报 + 误报并存 |
| `nmap -sT -p-` | 报 210 个 open | 全部假阳性（本例仅 6 个真开） |
| 高并发 asyncio 全端口 | 报 465 个 open | 全假阳性（连接队列与中间设备 RST 竞态） |
| 串行 connect_ex ×2 | 6 个 | **权威口径** |

结论：**非标准端口必须用串行建连做一次全端口复核**。本例 13555 在 naabu top-1000、两轮 nmap、
以及此前的 16 端口清单里从未出现过——按"常见端口 + 扫描器"的常规打法会直接错过这个管理面。

---

## Step 1 TLS 证书链自证：这是宝塔面板，不是指纹猜测

```bash
openssl s_client -connect 110.42.5.89:13555 -servername 110.42.5.89 </dev/null 2>/dev/null \
  | openssl x509 -noout -subject -issuer -dates -ext subjectAltName
```

期望回显（本例原样）：

```
depth=2 C=CN, O=堡塔, CN=堡塔
depth=1 C=CA, O=宝塔面板, CN=宝塔面板
depth=0 C=CN, O=110.42.5.89, CN=110.42.5.89
X509v3 Subject Alternative Name:
    IP Address:110.42.5.89
Not Before: Oct  8 04:41:05 2025 GMT
Not After : Oct  6 04:41:05 2035 GMT
PKEY: RSA 4096
```

**判据（同时成立）**
1. 证书链里出现 `O=宝塔面板 / CN=宝塔面板` 与 `CN=堡塔`，两级都是自签（issuer 即自身）；
2. `SAN = IP Address:<目标IP>`，写死裸 IP、没有真实域名；
3. 十年期有效期（宝塔安装时生成的默认自签证书典型特征）。

→ 证书由宝塔面板自己签发，端口上跑的就是宝塔面板 HTTPS 管理面。
→ SAN 是裸 IP、无业务域名，说明**没有经过反代/CDN，是源站直服**。

> 反面：若证书 CN 是业务域名（如 Let's Encrypt 签发的站点证书），那不是宝塔管理面，别混判。
> 若证书链里看不到 宝塔/堡塔，说明要么不是宝塔（可能是 1Panel/其他面板），要么被前置反向代理换过证书。

---

## Step 2 HTTP 面特征：安全入口拦截页 + 宝塔会话 cookie

```bash
curl -sk --noproxy '*' -D - -o /dev/null https://110.42.5.89:13555/
```

期望回显：

```
HTTP/1.1 404 Not Found
Content-Type: text/html
Content-Length: 146
Server: nginx
Set-Cookie: 46eb21b45f225301728ba2f75f84b781_ssl=; Expires=Thu, 01 Jan 1970 00:00:00 GMT; Max-Age=0; Path=/
```

**判据**
- `Set-Cookie: <32位hex>_ssl=` —— 宝塔面板的会话 cookie 命名（每次请求前缀固定）；
- 固定 `404 + Content-Length: 146` —— 安全入口（entrance）未带对时的拦截页；
- `Server: nginx` —— 宝塔自身用 nginx 前置自己的面板服务。

---

## Step 3 安全入口判据（决定性一步）

```bash
for p in / /login /login.html /bt /panel /admin /manage /vcode /config /api \
         /site /database /ssl /favicon.ico /robots.txt /static/ /check_panel; do
  printf '%-14s -> ' "$p"
  curl -sk --noproxy '*' -o /dev/null -w '%{http_code}|%{size_download}|%{redirect_url}\n' \
       "https://110.42.5.89:13555$p"
  sleep 1.2          # 间隔 ≥1.2s，避免触发面板/防火墙限速
done
```

本例回显：**17/17 全部 `404|146|`**（无 redirect、无 200、正文无任何宝塔登录页文案）。

| 观察 | 结论 |
|---|---|
| 17 条路径全 404 / 146B / 无差异 | 安全入口**已启用**，匿名者取不到登录页 |
| 任一路径 200 且正文含宝塔登录表单 | 安全入口**未启用**，登录页直接暴露（暴露面更大） |
| 部分路径 302 到同一 location | 记录该 location，可能是 entrance 泄露 |

**注意**：`404 + 146B` 是"路径错误"的统一响应，不能据此认为"面板不存在"。
只有"端口能通 + TLS 是宝塔自签 + 有 `_ssl` cookie"三条同时成立，才能判定为"面板存在但被安全入口挡住"。

---

## Step 4 裸 TCP 排除：该端口只接受 TLS

对 13555 直接发非 TLS 字节，全被重置或超时：

| 探针 | 结果 |
|---|---|
| `redis-ping`（`*1\r\n$4\r\nPING\r\n`） | ConnectionResetError |
| `GET / HTTP/1.0\r\n\r\n` | ConnectionResetError |
| `SSH-2.0-probe\r\n` | ConnectionResetError |
| 裸 `\r\n` / `\x00\x00\x00\x00` | TimeoutError |

→ 不是明文 HTTP、不是 Redis、不是 SSH；是纯 TLS 服务，与前两步结论一致。

---

## 常见失败原因（先查这几条再下结论）

1. **走了代理**：TLS 握手 EOF、curl `000`、端口"全不通" ⇒ 一律 `--noproxy '*'` 直连重测。
2. **只信 nmap / naabu**：本例 nmap -sS 漏掉真实开放的 888，-sT 与高并发 asyncio 大量误报 ⇒
   必须串行 connect_ex 复核，且每个端口连两次。
3. **用 http:// 打非标端口**：宝塔只在该端口起 HTTPS，`http://` 会挂住/空回而被误判"端口不通"。
4. **openssl 不带 `-servername <IP>`**：部分 nginx 在没有 SNI 时不下发证书，看到的是空证书链。
5. **探测间隔太密**：连续高速请求会触发面板/防火墙限速，出现"部分 404 部分 502/000"的抖动，
   被误读为"路径存在差异"。本例固定 ≥1.2s 间隔。
6. **把"有面板"写成"已失陷"**：安全入口启用 + 未拿到 entrance 路径时，实际不可匿名直达，
   只有"管理面暴露"这一个事实，定级必须压到 low。

---

## 影响边界与定级

- 该面板在公网非标端口（13555）直接监听，任何匿名者**只要拿到 8 字符安全入口路径**即可到达登录页，
  进而做口令验证 ⇒ 这是一条通往服务器 root 与面板内数据库列表/root 口令的独立链路。
- 但本轮**未取得任何会话或口令、未拿到 entrance 路径、未读任何站点/数据库数据**，
  17 条路径全 404 亦未见任何非预期访问验证漏洞 ⇒ **定 low（管理面暴露的事实取证）**。
- 若后续取得 entrance 路径并命中弱口令，应直接升 high/critical 并另立条目。

## 证伪条件
1. 证书链不含 `CN=宝塔面板` / `CN=堡塔` ⇒ 不是宝塔面板（本例 depth 1/2 两级均为宝塔自签，未触发）。
2. 任一探测路径返回 200 或宝塔登录页 HTML ⇒ 安全入口未启用，暴露面更大（本例 17/17 全 404/146B，未触发）。
3. 串行复核后该端口拒连 ⇒ 端口不开放（本例 OK ×2/2，未触发）。
4. 换一个出口地址后该端口变不可达 ⇒ 存在来源 IP 白名单。
   **本例未换源验证**（执行机只有一个公网出口），此点如实标注为未测，不要当成已排除。

## 关联条目 / 与既有结论的关系
- 同主机的源站身份与 CDN 绕过取证（证书 CN/SAN、动态接口逐字段比对、首页 md5、22/3306/888 探针）
  见知识库条目 `qiufeng-faka-origin-ip-edgeone-direct-bypass-ssh-mysql-expos`（id 27362）。
- **修正**：该条目 Step 4 的"真开放仅 22/80/443/888/3306"已被本条取代，权威端口面为
  **22 / 80 / 443 / 888 / 3306 / 13555**（13555 为宝塔面板）。
- 不同主机上的 1Panel 面板（9527/13192）与宝塔不是一回事，判定链不通用：
  1Panel 看 `/api/v2/core/auth/setting` 与 1441B 拦截页，宝塔看 `_ssl` cookie 与 146B 404。