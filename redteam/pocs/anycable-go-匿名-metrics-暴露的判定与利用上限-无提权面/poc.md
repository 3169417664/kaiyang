## 判据
- `GET /metrics` 返回 200 且正文含 `anycable_go_*` / `anycable_clients_num` 一类指标 → 确认 AnyCable-Go。
- `GET /health` 返回文本 "Ah, ha, ha, ha, stayin' alive, stayin' alive." → AnyCable 系（该文案是 AnyCable 健康检查的默认彩蛋，可作指纹）。
- 带 `?cb=<random>` 再取一次：若 `cf-cache-status` 由 HIT 变 MISS 且 `Last-Modified` = 当前时刻，说明端点是活体实时计算而非陈旧快照（可作为实时监控 oracle：clients_num / failed_auths_total / rpc_call_total）。

## 可泄露内容
`anycable_go_clients_num`、`clients_uniq_num`、`broadcast_streams_num`、`broadcast_msg_total`、`remote_commands_total`、`rpc_call_total`、`failed_auths_total`、`goroutines_num`、`mem_sys_bytes`。可侧写 PubSub 架构、实时流量规模与健康度；不含订阅者身份、频道名或消息内容。

## 利用上限（实测阴性）
1. 管理/调试面在 AnyCable-Go 默认配置下不存在：`/debug/pprof/*`、`/debug/vars`、`/rpc`、`/broadcast`、`/stats`、`/cable`、`/ws` 全 404（AnyCable-Go 仅在显式开启 debug 时暴露 pprof）。
2. WS 端点（常见 `/v1` 或 `/cable`）鉴权由服务端强制：尝试 query(`api_key`/`token`)、header(`X-Api-Key`/`Authorization: Bearer`)、`Origin` 伪装、`Sec-WebSocket-Protocol: actioncable-v1-json`、路径带 key —— 握手 101 后仍一律立即下发 `{"message":"...invalid API key"}` + disconnect。**不要对 API key 做爆破**（会推高 failed_auths 并触发告警）。
3. Go 编译单体，无上传/模板/文件读写面 → 不可能落 webshell；这条链的产出上限就是"信息泄露"，不存在 脚本驻留入口。
4. `/.git/config`、`/.env` 一类路径常被 Cloudflare WAF 直接 403（Attention Required 页），403 不等于源站泄露。

## 收口口径
若同时满足"WS 鉴权无法绕过 + 无 pprof/debug/rpc + 无源码/配置泄露"，即以 low/info-leak 上报并在报告里写明利用上限，把精力转回主线；唯一可回头捡的条件是该主机出现新的匿名 200 端点或 WS 鉴权行为改变。