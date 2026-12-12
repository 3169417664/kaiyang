# 已证否：noVNC /vnc/websockify 服务端侧三个扩展面全阴性

## 0. 一句话

`admin.hazewang.cn /vnc/websockify`（零鉴权，RFB 3.8，security type 1=None，ServerInit 1280x800 name=`VM-0-10-opencloudos:99`）的后端是**裸 x11vnc + websockify**，不具备 token 插件、UltraVNC 文件传输、扩展剪贴板三者中任何一个。**且它遇到不认识的扩展消息不是忽略，而是直接断链**——这一点比"不支持"更要紧，乱发扩展包会踢掉当前会话。

## 1. ① token 插件：阴性

同一入口发 5 组带完整 WS 升级头（`--http1.1 --noproxy '*'`），全部返回 `HTTP/1.1 101 Switching Protocols`，且服务端首帧 WS 二进制消息恒为 14 字节 `RFB 003.008\n`（hex `820c 524642203030332e3030380a`）：

| 变体 | 结果 |
|---|---|
| 无 token | 101 + `RFB 003.008` |
| `?token=ZZPROBE207` | 101 + `RFB 003.008` |
| `?token=`（空值） | 101 + `RFB 003.008` |
| `?token=admin.hazewang.cn:5900`（指向另一 host:port） | 101 + `RFB 003.008`，**未转向任何目标** |
| `?token=%%%INVALID@@@` | 101 + `RFB 003.008`，无 400/403/404 |

`Sec-WebSocket-Protocol` 恒为 `binary`，零重定向、零状态码差异。

**判据结论**：`--token-plugin` 未启用。token 不能作为目标选择器，**不存在**端口转发 / 内网探测原语。

> 坑：每组 curl 都 `exit=28`（6s 超时）。这是正常的——101 之后服务端等客户端发 RFB 首帧，`-m` 到点就断。不要把它误读成"请求失败"。

## 2. ② UltraVNC filexfer：阴性，且会打断会话

**因果对照（同一 WS 会话，会话 v4）**：

1. 先连续 3 次全帧 `FramebufferUpdateRequest(type=3, incremental=0, 0,0,W,H)`，全部成功 —— 每次 4,096,016B，`raw_sha256_16` 恒 `c63339627104ab49`，`nonblack_px=60/1024000`，间隔 2.2s（≤0.5fps）。**证明多帧/全帧请求本身不会断会话。**
2. 随后发 `fb 00 0000 00000004 00000000 "RFB 0"`（type=251, contentType=0, contentParam=0, size=4, length=0）→ **5.0s 无任何入站消息**，再取帧 `r=None`，会话已不可用。

**会话 v3 拿到更直接的证据**：同一步收到 websockify 主动下发的 WS close 帧 `03e8`(1000) + 明文 `"Target closed"`（hex `03e854617267657420636c6f736564`）——上游 VNC target 连接被断开。语义很清楚：x11vnc 读不了这个消息的长度，RFB 字节流错位，websockify 收尾。

**被动对照**：ServerInit 后静默 3.0s，服务端零主动消息（纯客户端驱动，不做 filexfer 能力通告）。

**判据结论**：未启用 `-ultrafilexfer`，无文件传输通道，**也就没有宿主文件读取面**。

## 3. ③ ExtendedClipboard：阴性，扩展格式是致命触发器

| 动作 | 结果 |
|---|---|
| 普通 `ClientCutText`（正长度，`ZZPROBE207-CLIP`） | **会话存活**，随后全帧仍为 `c63339627104ab49` → CutText 通道本身不致断 |
| 扩展 Caps `06 000000` + `len=-8` + `01000001 00000000` | **会话 1、2 均立即 EOF，且无 close 帧**（连 "Target closed" 都没给） |
| 扩展 Peek `0x04000001` / Request `0x02000001` | 未及测试（Caps 已断链） |

Caps 报文严格按**目标自托管**的 `https://admin.hazewang.cn/vnc/core/rfb.js`（noVNC 1.6.0）`extendedClipboardCaps()` 构造——`data[0]=Actions=0x01`、`data[3]=Formats=0x01`、再跟 4 字节 size；`clientCutText(sock, data, extended=true)` 把长度取负。**格式没写错**，是服务端不认。

全程 4 条会话**未收到任何一条 ServerCutText**（标准或扩展）。这解释了历史基线"剪贴板恒空"——不是碰巧没内容，是服务端根本没实现。

## 4. 复用口径（后续 worker 必读）

- **不要再投预算**探这三面。目标②在这条通道上的宿主级载体到此收口。
- 该后端**单客户端独占**：断链后需等槽位释放。本次实测会话间隔 95s 均能正常重连。
- 任何 0xfb(251) 或负长度 ClientCutText 都会**打断当前桌面会话**，出手前先想清楚有没有必要。
- `"Target closed"` 这种回传意味着 websockify 会把上游异常原因透给客户端——可借此粗探上游 VNC 存在性，但同样会断链。

## 5. 证伪条件

取得 x11vnc 启动参数（`-ultrafilexfer` / `-rfbversion`）或 websockify 配置（`--token-plugin` / `--token-source`）后本结论作废重测；目标升级 x11vnc/libvncserver 版本，或换用 TigerVNC / UltraVNC 服务端，②③ 需重测。