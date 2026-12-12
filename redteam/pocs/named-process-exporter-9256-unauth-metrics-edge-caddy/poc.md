# CDN 边缘未授权暴露 named-process-exporter（9256）

## 结论

9256/tcp 上的 `named-process-exporter` 没有任何鉴权：

- `GET /` → 200，`<title>Named Process Exporter</title>`（指纹）
- `GET /metrics` → 200，纯文本 Prometheus 指标，本批约 16 KB

`/metrics` 泄露边缘主机上常驻进程的**精确身份**：

```
namedprocess_namegroup_num_procs{groupname="caddy"} 1
namedprocess_namegroup_num_procs{groupname="caddy_gate"} 1
namedprocess_namegroup_open_filedesc{groupname="caddy"} 762
namedprocess_namegroup_memory_bytes{groupname="caddy",memtype="resident"} 3.47897856e+08
namedprocess_namegroup_cpu_seconds_total{groupname="caddy",mode="user"} ...
namedprocess_namegroup_threads{groupname="caddy_gate",...}
namedprocess_namegroup_oldest_start_time_seconds{groupname="caddy"} ...
```

价值：

- 确认边缘只跑 Caddy 一个站点代理，`caddy_gate` 是网关侧同源进程 → 后续打边缘进程面时有明确目标，不必盲猜；
- 文件描述符、内存、线程数、启动时间可用于判断重启/扩缩容与负载，属于主机侧信道；
- 常与同机未授权的 `9100` node_exporter 配合（本批边缘同时开）。

## 前置

- 能直连边缘 IP 的 9256/tcp（本批走 HTTP 明文）。
- 本机若有系统级 HTTP 代理，`curl` 必须加 `--noproxy '*'`，否则代理先回 502。

## 复现

```bash
# 0) 单点指纹
curl -sS --noproxy '*' -D - http://103.249.108.10:9256/ | head -8
#    → HTTP/1.1 200 / Content-Type: text/html; charset=utf-8 / <title>Named Process Exporter</title>

# 1) 取指标
curl -sS --noproxy '*' http://103.249.108.10:9256/metrics -o m.txt
wc -c m.txt                      # 16111
grep -o 'groupname="[^"]*"' m.txt | sort -u
#    → groupname="caddy" / groupname="caddy_gate"

# 2) 批量确认共性（不要只看单点）
for ip in 202.79.172.240 202.79.172.242 103.249.108.10 103.249.108.72 206.119.188.75 206.119.188.77; do
  printf '%s ' "$ip"
  curl -sS --noproxy '*' -m 5 -o /dev/null -w '%{http_code}\n' "http://$ip:9256/"
done
#    → 6/6 均 200
```

## 判据

| 现象 | 结论 |
|---|---|
| `/` 200 且正文含 `Named Process Exporter` | 未授权暴露成立 |
| `/metrics` 200 且含 `namedprocess_namegroup_*` | 指标可读，取 `groupname=` 做进程画像 |
| `/metrics` 401 | 该节点加过 basic auth，换节点 |
| 连接 refused / 超时 | 该边缘未部署，剔除，不推翻其它节点结论 |
| 200 但正文是代理错误页 | 没加 `--noproxy '*'`，本地代理污染 |

单点 200 只算单点暴露；要判定"边缘共性"必须多点复测并给出 n/n。

## 失败时的常见原因

- 漏 `--noproxy '*'`：本机代理直接 502，误判成服务不可用。
- 扫到的是回源域名而非边缘 IP：9256 只在边缘开。
- 把 `/metrics` 当唯一路径：先用 `/` 做指纹，命中再取指标，避免对全网段盲扫大响应。
- 拿 401 当证伪：401 是鉴权，不是不存在。

## 证伪条件

某边缘 9256 返回 401 或 connection refused，则该节点不成立；若全批都如此，则本条对这批目标失效（漏洞本身仍可能存在于其它边缘）。