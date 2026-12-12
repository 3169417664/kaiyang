# macOS 下绕 mihomo/Clash TUN 做真直连扫描（IP_BOUND_IF 法）

## 原理
mihomo TUN 模式接管默认路由后，`netstat -rn` 可见 `128.0/1 → utunX` 与 `default → utunX` 两条劫持路由：本机所有裸 socket 连接先被 TUN 收下（connect 秒成功），再由 mihomo 按规则转发——这就是 connect 扫描全端口"假开放"的根因；而 socks 入口(CONNECT)对 Host:IP 字面量探针可能被 sniffer 重路由吃掉（全零字节）。

## 真直连方法（不改路由表、零 sudo）
macOS 专属 socket 选项 `IP_BOUND_IF`(=25，IPPROTO_IP)：把 socket 绑到物理网卡，包直接从 en1 发往默认网关，完全绕开 TUN。
```python
import socket
IDX = socket.if_nametoindex("en1")          # 物理网卡
s = socket.socket()
s.setsockopt(socket.IPPROTO_IP, 25, IDX)    # IP_BOUND_IF=25 (macOS)
s.settimeout(2)
s.connect(("TARGET_IP", port))
```
curl 等价：`curl --interface en1`（绑源 IP 但路由仍走 TUN 时，必须用 socket 级 IP_BOUND_IF 才真正绕开）。

## 判定口径（直连通道增强版）
- ConnectionRefused（秒 RST ~40ms）= closed（直连下判定干净）
- connect 超时 = FILTERED（先怀疑限速瞬态丢包：换 80 conn/s 慢速复扫，RST=closed 坐实、仍超时=稳定 DROP 规则）
- connected + 应用层字节 = OPEN；connected + 零字节 = CONN-ZERO（试 TLS 握手——纯 TLS 服务对明文探针零字节/RST）

## 实测锚点（166.75.91.5，2026-11-03）
65530 口 97.8s 扫完（200 并发 1000 conn/s）：RST 62508 / 瞬态 FILTERED 3020 / OPEN 1 / CONN-ZERO 1；3020 慢速复扫 → 3003 RST + 17 稳定 DROP。高速率触发的瞬态限速丢包是全端口扫描最大假阳性源，务必复扫。

## 证伪条件
目标侧按源 IP 出口差异化封禁时，直连视角的 DROP 集与代理视角不同；结论均属"该源 IP 视角"。