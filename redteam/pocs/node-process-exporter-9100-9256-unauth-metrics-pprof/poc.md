# Prometheus node_exporter(9100) / process-exporter(9256) 未鉴权 /metrics + /debug/pprof 全套暴露

## 前置条件
- 目标 9100（node_exporter）/ 9256（process-exporter）对公网可达（本例同簇 3 台主机全中）
- exporter 未配置 --web.config.file（basic auth/TLS）——默认安装即裸奔
- 无需任何凭据

## 复现步骤
1) 全端口扫描阶段标出 9100/9256；
2) 直连验证（必须 --noproxy '*'，避免系统代理污染结论）：
   curl -sS --noproxy '*' http://<TARGET_IP>:9100/metrics -o m.txt -w '%{http_code} %{size_download}\n'
   # 判据：200 + 正文含 node_exporter_build_info{...version="1.8.2"}
3) 取画像（grep 即可）：
   node_uname_info  → 主机名（nodename）/内核版本（release）
   node_os_info     → 发行版（pretty_name，如 Ubuntu 22.04.5 LTS）
   node_dmi_info    → Supermicro/Intel 主板与机箱序列号（board_serial/chassis_serial）
   node_network_info→ 网卡 MAC；node_disk_* → 磁盘型号与序列号
4) pprof 全套：
   GET /debug/pprof/        → 200 索引页，列出 allocs/block/goroutine/heap/mutex/profile/threadcreate/trace 与 full goroutine stack dump
   GET /debug/pprof/cmdline → exporter 二进制绝对路径（如 /usr/local/node_exporter/node_exporter）
5) 9256 同套路：/metrics（进程画像：进程名/资源占用/启动时间）+ /debug/pprof/cmdline（process-exporter 部署路径）

## 判据
- /metrics 200 且含 *_build_info / node_uname_info ⇒ 未鉴权暴露成立
- /debug/pprof/ 返回 200 索引页 ⇒ pprof 全套可用（heap/goroutine/trace/profile 可直接拉取）
- 多台同簇 IP 均命中 ⇒ 可交叉拼出集群拓扑与命名规律

## 价值
- 主机画像：主机名命名规律（集群角色编号）、OS/内核版本、硬件序列号、MAC、磁盘序列 → 基础设施指纹与归属关联
- 资源画像：pprof heap/goroutine/profile 可做 CPU/内存画像型资源消耗
- cmdline 泄露部署路径（/usr/local/<exporter>/）⇒ 目录结构与部署习惯线索

## 失败时的常见原因
- 本机走了系统代理污染结论 → 必须 --noproxy '*'（或 python socket 直连）
- exporter 配置了 --web.config.file → 返回 401，此路不通
- 仅绑定内网/防火墙拦截 → 连接拒绝/超时
- 有边缘网关只转发 80/443 → 9100/9256 打到的是别的服务（看 server 头与正文指纹）

## 相关条目
- KB id 502：CDN 边缘 named-process-exporter 9256 变体（泄露 caddy/caddy_gate 进程身份），判据可复用