# OpenTelemetry Collector（otelopscol）20201 /metrics 无认证对外暴露

## 1. 前置条件

- 目标主机 **20201/tcp** 可达（本机直连即可，无需代理）。
- **无需任何凭据/Cookie/Token**。
- 该端口是 Google Cloud Ops Agent 内置 OpenTelemetry Collector（`otelopscol`）的 Prometheus 暴露口，默认监听 `0.0.0.0:20201`；未做回环绑定/认证时即对公网可读。

## 2. 请求与判据

```bash
curl -s --noproxy '*' -D - http://<IP>:20201/metrics -o metrics.txt
```

实测回执（原文节选）：

```http
HTTP/1.0 200 OK
Content-Type: text/plain; charset=utf-8
Content-Length: 141524

# HELP otelcol_process_uptime ...
target_info{service_instance_id="2de49ea5-253d-4418-b9b4-db1e26a855df",service_name="otelopscol",service_version="v0.145.0"} 1
otelcol_process_uptime 8.974838406680483e+06
otelcol_receiver_accepted_metric_points{receiver="hostmetrics/hostmetrics",transport=""} 1.62350481e+08
googlecloudmonitoring_point_count{status="OK"} 1.5204471e+08
grpc_client_attempt_duration_*{grpc_target="passthrough:///monitoring.googleapis.com:443",grpc_status="PERMISSION_DENIED"} ...
```

**判据（三条同时成立）**：

1. HTTP 200 + `Content-Type: text/plain; charset=utf-8` + 正文为 100KB 级 Prometheus 文本；
2. 正文含 `target_info{...service_name="otelopscol",service_version="v0.145.0"} 1`；
3. 正文含 `otelcol_process_uptime` / `otelcol_receiver_accepted_metric_points` / `googlecloudmonitoring_point_count`。

**负向对照（必做）**：`GET http://<IP>:20201/` 应回 `404 page not found`（Go net/http 默认 Not Found，19B），用来排除「统一伪造 200」或「反向代理兜底页」。

## 3. 影响与边界

- **已泄露**：GCP + Google Cloud Ops Agent（`otelopscol v0.145.0`）部署形态、进程运行时长（`otelcol_process_uptime` ≈ 8.97e6 秒 ≈ 103.8 天）、receiver/exporter 拓扑、GCP 监控写入状态（`grpc_status="PERMISSION_DENIED"`）。
- **未泄露**：DB/Redis 连接串、凭据、业务指标、请求路径、用户数据。全文标签键只有 `le / grpc_target / grpc_method / grpc_status / processor / otel_signal / exporter / receiver / scraper / transport / filter / data_type / cause / status`，无 `project/instance/host/job` 等可定位业务的值。
- **定级 low**：纯只读监控元数据，无写入面、无 DoS；属 Google Cloud Ops Agent 默认监听行为。

## 4. 失败时的常见原因

| 现象 | 原因 |
|---|---|
| 连接超时 / HTTP 000 | 端口未开放或被防火墙/安全组拦截；换直连出口重试 |
| 404 `404 page not found` | 该端口不是 otelcol metrics，或路径不是 `/metrics`（换 `/metrics` 再试） |
| 401 / 403 | 已启用认证或仅绑 127.0.0.1（此时结论不成立） |
| 返回 HTML/代理页 | 走了 HTTP 代理；必须 `--noproxy '*'` 直连 |
| 正文是其他服务的指标 | 端口被别的 exporter 复用；用 `target_info` 的 `service_name` 判型 |
| 正文含 `otelcol_*` 但无 `target_info` | 旧版本 otelcol 可能不输出 target_info；改用 `otelcol_process_uptime` + `otelcol_build_info` 判型 |

## 5. 修复建议

- Collector 管理口仅绑 `127.0.0.1`（`--set=service.telemetry.metrics.address=127.0.0.1:20201`），或加 mTLS/基本认证；
- GCP 防火墙/安全组限制 20201 源 IP；
- 不要把 `/metrics`、`/debug` 等管理/诊断端口映射到公网。