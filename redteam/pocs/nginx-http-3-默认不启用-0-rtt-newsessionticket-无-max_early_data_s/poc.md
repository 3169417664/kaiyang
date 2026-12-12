# nginx HTTP/3 无 0-RTT 的判定与证否（阴性基线）

## 适用面
- 任何 nginx `ngx_http_v3_module`（实验性 http3）端点，用于快速判定 0-RTT 是否启用、是否存在票据重放原语。
- 本例目标：45.115.126.242:443/udp（SNI/Host=about-baijia.com.cn，`server: nginx` 无版本）。结论：0-RTT 未启用（阴性）。

## 判据链（三步，缺一不可）
1. **服务端报价**：完整 QUIC v1 握手后收 `NewSessionTicket`，看 `max_early_data_size`。
   - `None`（扩展缺失）= 服务端不接受 early data（nginx `ssl_early_data` 默认 off）；
   - `0xFFFFFFFF` = 报价 0-RTT（KB 里 c46qn.top 的阳性形态）。
2. **正常复用对照**：`configuration.session_ticket=ticket` 新建连接 → `session_resumed=True`、`early_data_accepted=False`、qlog 中 `0RTT` 包数=0（aioquic 在服务端未报价时不发 early data）。
3. **强制 early-data 判别（关键）**：本地把 `ticket.max_early_data_size` 强置 `0xFFFFFFFF`，再建连接并**立即**发请求（`wait_connected=False`），用 qlog 统计 `packet_sent` 的 `header.packet_type`：
   - 若 `0RTT` 包≥1 且 frames 含 `stream`，说明 early data 确实上线；
   - 若同时 `early_data_accepted=False` 且出现 `1RTT stream` 重传包 → 服务端丢弃 0-RTT，无 0-RTT 处理；
   - 若 `early_data_accepted=True` → 服务端真接受（进入重放测试）。

## 本例实测结果（2026-11-04）
- 票据：256B，`max_early_data_size=None`（两次签发一致）。
- 正常复用：`session_resumed=True`、`early_data_accepted=False`、qlog 0RTT=0。
- 强制 early-data：同票据连用 2 次 GET /track.php，均 `qlog_0rtt_pkts=1`（frames=["stream"]）、`early_data_accepted=False`、`qlog_1rtt_stream_pkts=2`、请求降级 1-RTT 返回 200/473B。
- ⇒ 0-RTT 关闭，票据重放/绕连接级限速的前提不存在。会话票据可复用于普通 1-RTT 恢复，不构成漏洞。

## 常见误判
- `max_early_data_size=None` 不等于“票据不可复用”：`session_resumed=True` 是正常 PSK 恢复，与 0-RTT 无关。
- 只在服务端未报价时观察 `early_data_accepted=False` 不足以证明“服务端会拒”，必须做第 3 步强制 early-data + qlog 计数才能区分「客户端没发」与「服务端丢弃」。
- 探针端点要无副作用或用幂等 GET；本环境用 /track.php 的 GET 形态仅读、POST site_id=1 才是观察型写。

## 复测条件
nginx 开启 `ssl_early_data on`（票据出现 max_early_data_size=0xFFFFFFFF）、http3 配置变更、或端点迁移即重测；若升级后出现 0-RTT 报价，按阳性流程做同票据多次 use 的反重放矩阵。