# SSH-over-WebSocket 网关零凭据暴露（CDN 443 → sshd 字节桥）

## 一句话
一个静态首页只有 0 字节空壳的子域，在 CDN 443 上对**完全匿名**的 HTTP Upgrade 直接回 `101 Switching Protocols`，并立刻下发 SSH 服务端 banner —— 说明流量被原样桥接到一台真实 sshd，等价于把内网 SSH 端口发布到公网 CDN，绕开源站端口过滤。

## 前置条件
- 目标域名可达（Cloudflare/其他 CDN 前置均可，不必知道源站 IP）
- 零凭据：不需要 Cookie / Authorization / 用户名 / 口令
- curl 8.x（`--http1.1`）或任意支持 HTTP/1.1 Upgrade 的客户端；python3 标准库即可做二次复核

## 0) CDN 前置确权
```bash
H=<TARGET_HOST>
curl -sS -A "$ARTEX_UA" "https://$H/cdn-cgi/trace"
# 期望：HTTP/2 200, content-type: text/plain, 数百字节
# 关键字段：h=$H / tls=TLSv1.3 / warp=off  → 说明 TLS 由边缘终止，不是源站直连
```
非 Cloudflare 目标可跳过此步，用响应头 `Server`、`Cf-Ray`/`X-Cache`/`Via` 判断前置层。

## 1) 阴性对照：先证明静态面是空壳
```bash
curl -sS --http1.1 -A "$ARTEX_UA" -D hdr.txt -o body.bin "https://$H/"
wc -c body.bin; cat hdr.txt
# 期望：HTTP/1.1 200，Content-Length: 0，body 0 字节
# 且【无 content-type、无 set-cookie、无任何 <script>/JS 引用】
```
这一步是排除「ttyd/gotty/wetty 之类网页终端伪装成空页」的关键：0 字节 + 无 JS ⇒ 不存在前端面板，后续 101 不是静态页面行为。

## 2) 核心判据：匿名 WS 握手 + 首帧 SSH banner
```bash
KEY=$(python3 -c 'import os,base64;print(base64.b64encode(os.urandom(16)).decode())')
curl -sS --http1.1 -A "$ARTEX_UA" \
  -H 'Connection: Upgrade' \
  -H 'Upgrade: websocket' \
  -H 'Sec-WebSocket-Version: 13' \
  -H "Sec-WebSocket-Key: $KEY" \
  -H 'Sec-WebSocket-Protocol: ssh' \
  -D hdr101.txt -o frame.bin --max-time 15 "https://$H/"
head -1 hdr101.txt          # 期望 HTTP/1.1 101 Switching Protocols
xxd -l 32 frame.bin
# 期望首帧：82 15 53 53 48 2d 32 2e 30 2d 4f 70 65 6e 53 53 48 5f 37 2e 34 0d 0a
#           = \x82\x15 (FIN+binary, len=21) + "SSH-2.0-OpenSSH_7.4\r\n"
```
判读：
- `0x82` = FIN=1、opcode=0x2（binary），未 mask（服务端→客户端）
- `0x15` = payload_len 21
- payload 必须以 `SSH-2.0-` 开头；这代表 WS 字节流直接接在 sshd 的传输层上

## 3) 反缓存 / 反回放判据（必做）
- 换一个新的随机 `Sec-WebSocket-Key`，`Sec-WebSocket-Accept` 必须随之改变。
- 正确值应等于 `base64(sha1(key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"))`：
```bash
python3 - "$KEY" <<'PY'
import sys,hashlib,base64
k=sys.argv[1]
print(base64.b64encode(hashlib.sha1((k+"258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest()).decode())
PY
```
若不同 key 下 Accept 恒定 ⇒ 是录制回放/静态桩，本条不成立。

## 4) 子协议与实现独立性复核
- 把 `Sec-WebSocket-Protocol` 从 `ssh` 改成 `tty`（或 `binary`）再打一次：本类网关**忽略子协议**，同样 101 且首帧同为 SSH banner ⇒ 说明是原始字节桥，不做 tty/ssh 分支。
- 换实现复核（python 裸 TLS + 手写 Upgrade 报文），解析帧头：
```python
import os, ssl, socket, base64, struct
HOST = "<TARGET_HOST>"
ctx = ssl._create_unverified_context()
s = ctx.wrap_socket(socket.create_connection((HOST, 443), timeout=15), server_hostname=HOST)
key = base64.b64encode(os.urandom(16)).decode()
req = (f"GET / HTTP/1.1\r\nHost: {HOST}\r\n"
       f"Connection: Upgrade\r\nUpgrade: websocket\r\n"
       f"Sec-WebSocket-Version: 13\r\nSec-WebSocket-Key: {key}\r\n"
       f"Sec-WebSocket-Protocol: ssh\r\nUser-Agent: probe\r\n\r\n")
s.sendall(req.encode())
buf = b""
while b"\r\n\r\n" not in buf:
    buf += s.recv(4096)
print(buf.split(b"\r\n")[0])            # 期望 101 Switching Protocols
def rd(n):
    d=b""
    while len(d)<n:
        c=s.recv(n-len(d))
        if not c: raise ConnectionError("closed")
        d+=c
    return d
h=rd(2); op=h[0]&0xF; ln=h[1]&0x7F
if ln==126: ln=struct.unpack(">H", rd(2))[0]
elif ln==127: ln=struct.unpack(">Q", rd(8))[0]
payload=rd(ln)
print(f"fin={h[0]>>7} opcode={op:#x} masked={h[1]>>7} payload_len={ln}")
print(payload)                          # 期望 b'SSH-2.0-OpenSSH_7.4\r\n'
```
- 三次不同实现/不同 key 必须给出三个互异的 `Sec-WebSocket-Accept`。

## 判据汇总（全部满足才算命中）
1. `GET /cdn-cgi/trace`（或等价头）证明 CDN 前置；
2. 裸 `GET /` 为 200/0B 空壳且无 content-type/JS（阴性对照）；
3. Upgrade 请求回 **101**，首帧 payload 以 `SSH-2.0-` 开头；
4. 换 key 后 `Sec-WebSocket-Accept` 变化且符合 SHA1 公式；
5. 换子协议 / 换客户端实现结论一致。

任一条不成立即**证伪**：回 200/0B、400、426、403、或首帧不是 SSH banner、或 Accept 恒定，都不算。

## 常见失败原因（按出现概率排序）
1. **curl 走了 HTTP/2**：h2 下 `Upgrade: websocket` 被忽略，必须 `--http1.1`。
2. **本机/平台 mitm 代理改写**：先 `--noproxy '*'` 直连（或 `requests(trust_env=False)`）对照；代理还会让 101 变成 200/000。
3. **把 0B 首页当"站点不存在"**：本类网关的静态面故意做成空壳，必须以 Upgrade 分支为准。
4. **读帧超时太短**：banner 可能在握手后几十~几百 ms 才到，`--max-time` 至少 10–15s；用 `-o` 落盘再 xxd，别用终端直接看（二进制会被吞）。
5. **子协议写错**：先试 `ssh`、再试 `tty`、再完全不带 `Sec-WebSocket-Protocol`；有的实现要求必须带，有的完全忽略。
6. **CDN 缓存/静态桩**：不换 key 反复请求会看到同一个 Accept，必须换 key 做差分。
7. **部分前置层要求 `Origin` 头**：补 `-H "Origin: https://$H"` 再试。

---

# 5) 传输层与认证面补全（把「只见 banner」推进到「可握手 + 认证方式已知」）

> 只拿到 banner 只能证明字节流桥接，**不能**定性为可登录。必须补发 client ident 行，
> 才能区分「网关只透传首帧」与「真正桥接到 sshd」。

## 5.1 补发 client ident → 回 SSH_MSG_KEXINIT(20)
在 101 会话里发一个二进制帧 `payload=b"SSH-2.0-probe_1.0\r\n"`（opcode=0x2、masked=1），
服务端回一帧 **1280 字节、首字节 `0x14`** 的 KEXINIT：
`00 00 04 fc 0a 14 12 01 ...`（packet_length=0x4fc、padding=10、msg=20）。
协商结果落在 aes128-ctr / hmac-sha2-256 / curve25519-sha256 系即证明传输层完整可用。

> 坑：严格实现的 OpenSSH 会等客户端先开口，只读 banner 会误判成「隧道只透传 banner」；
> 网关在无客户端数据时约 20s 主动 close(1000)。

## 5.2 交给 paramiko 完成传输层，取 host key 与认证方式
把 WS 包成 socket 交给 `paramiko.Transport(ws).start_client()`，再
`get_remote_server_key()` 取指纹、`auth_none('probe')` 取 `allowed_types`。实测输出形如：
```text
remote_version   = SSH-2.0-OpenSSH_7.4
host key         = ssh-ed25519 256bit  SHA256:<HOSTKEY_SHA256>
allowed auth     = ['publickey','gssapi-keyex','gssapi-with-mic','password']
```
`password` 在清单内 = 该管理面的口令认证对公网开放（可做受控弱凭据验证，非爆破）。

实现三坑（完整脚本见关联条目 `ssh-over-websocket-隧道识别与-paramiko-打通-cloudflare-443-catch-al`）：
1. `recv(n)` 必须带 pending 缓冲 —— paramiko 按字节 recv，截断丢字节会直接 EOFError；
2. `send` 必须返回字节数（返回 None 会让 paramiko 认为发送失败）；
3. 101 响应常不回 `Sec-WebSocket-Protocol`，标准 websocket 客户端会报 `Invalid WebSocket Header` → 必须手写握手。

## 5.3 同机判定：把 CDN 443 与源站直连端口绑到同一台机器
对候选源站端口只做 `start_client()`（**不认证**）取指纹，与 WS 通道逐字节比对，四项全同才算同一台：
```text
remote_version / host_key SHA256 / host_key MD5 / allowed auth 清单
```
判读价值：不是「某个子域上的另一台 SSH」，而是**该管理端口被整体搬到了 CDN 443** ⇒
源站端口过滤（filtered / ConnectionRefused）与网络层 ACL 形同虚设；
且 CDN 以自身出口 IP 访问源站并替换真实客户端 IP，目标侧基于 IP 的 fail2ban/auto-block 对该通道基本失效。

## 5.4 认证面实测（负面）：弱凭据 0 命中，重复尝试会被网关在 TLS 层切断
串行 `auth_password`，每轮重建 WS+SSH，间隔 ≥5s，累计 ≤50 次/入口、≤5 分钟：
```text
admin/admin            → AuthenticationException
admin/123456           → AuthenticationException
root/root              → CONN_ERROR  tls closed during upgrade   (第 1 次异常)
<业务相关账号>/<口令>   → AuthenticationException
jellyfin/jellyfin      → AuthenticationException
test/test              → CONN_ERROR  SSLEOFError UNEXPECTED_EOF  (第 2 次异常) → 停手
```
**结论：认证未被绕过。** 本条漏洞的实质是「管理面暴露 + 密码认证对外开放」，
不是「可未授权登录」，报告里不要写成未授权访问。
运维约束：该网关对重复失败连接有 TLS/Upgrade 层切断，第 2 次异常断开后就应主动停手，
继续打既拿不到有效结论、又容易触发封禁。

---

## 影响与后续（边界要写清）
- 影响：源站 SSH 端口（如 8022）对公网 filtered/ConnectionRefused，但该 WS 通道经 CDN 443 可达同一 sshd ⇒ 端口过滤与网络层 ACL 形同虚设；CDN 会以自身出口 IP 访问源站并替换真实客户端 IP，目标侧基于 IP 的 fail2ban/auto-block 对该通道基本失效（CDN 出口池可轮换）。
- **banner 命中 ≠ 可登录**：只证明字节流桥接到 sshd。传输层与认证方式的结论见第 5 节 —— 本例传输层可用、password 在 auth 清单内，但弱凭据实测 0 命中。
- 版本指纹有额外价值：`OpenSSH_7.4` 属 CentOS 7 / RHEL 7 世代（已 EOL）；若同域其他资产是 DSM/新版本 OpenSSH，可据此推断该网关背后是另一台独立主机，而不是 NAS 本机 sshd —— 反之若 host key 与 NAS 管理端口一致，则是 NAS 管理面被整体搬上 CDN。
- 定级：暴露面 **medium**（管理面公网可达 + 口令认证开放，但认证未被绕过、无未授权数据面）。

## 资产测绘提示
此类入口常藏在「看起来像占位」的子域里（`ssh.` / `gateway.` / `ws.` / `tunnel.` 前缀），首页 0 字节、无 content-type，很容易在资产梳理时被标成"空壳/无服务"而漏掉。对任何 0B 且 `Server: cloudflare` 的子域，补一发 Upgrade 探测成本极低。