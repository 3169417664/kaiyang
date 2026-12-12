# QUIC/HTTP3 0-RTT 会话票据无防重放 —— 检测与重放验证手册

## 适用面
- 任何 QUIC/HTTP3 服务端；本例为多租户分发集群（443/UDP，三节点 154.218.0.95 / .14 / .57，SNI c46qn.top，前端 Caddy）。
- 用途：判定目标是否签发无上限 early data 票据、是否真实接受 0-RTT、是否实施票据单次使用/anti-replay。

## 前置条件
- python3 + aioquic >= 1.7.2（自写客户端，开启 qlog 取证）。
- 目标 443/UDP 可达（TCP 443 正常不代表 UDP/QUIC 可达，先用 raw Initial + Version Negotiation 探一下：本例 VN 返回 versions=['0x1','0x6b3343cf','0xdaaafafa']，v2 握手 GET /health → 200）。
- 一个无鉴权、响应稳定的端点当探针（本例 POST /log_fail，任意 JSON 恒回 200 {"msg":"ok"}）。没有也能用幂等 GET 判 early_data_accepted，但无法证明数据被消费。
- 本机有 TUN/代理时，源地址绑物理网卡直连（本例绑 en1 192.168.2.101，绕开 utun5）。

## 步骤 1：取票据，看 max_early_data_size
- QUIC v1 连接（ALPN h3），握手完成后发一个 H3 请求。
- 收 NewSessionTicket，检查 max_early_data_size。
- 判据：0xFFFFFFFF(4294967295) = 服务端签发无上限 0-RTT 票据；0 = 禁用。
- 保存 ticket blob 供后续步骤。

## 步骤 2：验证 0-RTT 真实接受（区分"接受"与"握手后重传"）
- 新建 QUIC 连接，configuration.session_ticket=步骤 1 票据；connect() 后立即在同一 H3 连接发探针请求（同一 body），不等待握手完成。
- 判据（三者同时成立才算真接受）：
  1. tls.early_data_accepted == True
  2. 响应极快（本例 36~51ms；拒绝/重传场景 138~441ms）
  3. qlog 无 1-RTT stream 重传（接受场景 1rtt_stream_pkts=0、rx≈1420B；拒绝场景 =1、rx≈4521B）
- qlog 证据形态：packet_sent 0RTT frames=['stream'×4]。
- 对照组：不带票据连接发同一请求 → early_data_accepted=False，走 1-RTT。

## 步骤 3：重放判定（防重放缺失）
- 用同一张 ticket 连续新建 4 个连接（间隔 1s），每次都发同一 0-RTT 请求；集群多节点逐台做矩阵。
- 判据：多次 use 出现 early_accepted=True → 未实施单次使用/anti-replay。
- 本例结果：节点 .57 上 use0/use2/use3 三次 accepted（36~48ms）；节点 .95 use2 accepted（39ms）；节点 .14 use1 accepted（51ms）——同一票据跨节点/跨连接多次被接受为 early data。

## 失败时的常见原因
- early_data_accepted=False 但 200 很快返回：请求实际走了 1-RTT 重传，用 1rtt_stream_pkts 与时延区分，别误报。
- 部分节点接受、部分拒绝：多节点票据 anti-replay 状态不同步（本例即如此），必须逐台做矩阵，不能只测一台。
- 全部 use 都 False：可能是 ticket age 超窗，也可能是服务端有 bloom-filter 单次使用 —— 后者反而是「有防重放」的信号，此时应结论为 negative。
- 探针端点响应不稳定（限流/429）会污染时延判据，先确认 443 的限流节奏或改用无限流端点。

## 危害定级参考
- 0-RTT 重放转化为实际攻击需两个前提：受害者经 0-RTT 发送带副作用的非幂等请求（登录/改密/支付）+ 攻击者具备 MITM 位截获其票据与载荷。
- 若目标端点面全部无鉴权幂等（本例 /health /log_fail /check 三路由全无鉴权，10769 条目录枚举确认），重放原语无增量价值 —— 直接未鉴权 POST 更简单 —— 按 low / 不可实际利用收口。
- 本判定失效条件：平台日后经 HTTP/3 新增认证/事务类端点且客户端启用 0-RTT；或攻击者获得对真实用户的 TLS/QUIC 中间人位置。出现任一条件即重新评估为可利用。

## 修复建议（防御侧参考）
- 会话票据按需签发：max_early_data_size 设 0 或小上限，而非 0xFFFFFFFF。
- 服务端实施票据单次使用（anti-replay 存储/bloom filter + ticket age 窗口），或对非幂等方法（POST/PUT/DELETE）在 HTTP/3 层拒绝 early data。
- 无鉴权日志端点应考虑鉴权或限频，避免成为重放/污染目标。

## 原始验证证据（2026-11-03，aioquic 1.7.2，绑 en1 直连）
```
$ python3 test_0rtt_matrix.py 154.218.0.95 154.218.0.14 154.218.0.57
== 154.218.0.57
   ticket max_early_data=4294967295
   use0: early_accepted=True status=b'200' body=b'{"msg":"ok"}' t=48ms 0rtt_sent=True 1rtt_stream_pkts=0 rx=1420
   use1: early_accepted=False status=b'200' t=201ms 0rtt_sent=True 1rtt_stream_pkts=1 rx=4521
   use2: early_accepted=True status=b'200' t=36ms 0rtt_sent=True 1rtt_stream_pkts=0 rx=1420
   use3: early_accepted=True status=b'200' t=43ms 0rtt_sent=True 1rtt_stream_pkts=0 rx=1420
== 154.218.0.95 use2: early_accepted=True t=39ms 1rtt_stream_pkts=0
== 154.218.0.14 use1: early_accepted=True t=51ms
qlog（接受场景）: packet_sent 0RTT frames=['stream','stream','stream','stream']
接受时无 1RTT stream 重传，拒绝时有重传 → 0-RTT 数据确被服务端消费。
版本基线：raw Initial 0xdeadbeef -> 35B VN versions=['0x1','0x6b3343cf','0xdaaafafa']；v2 握手 GET /health -> 200
```