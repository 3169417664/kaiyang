# tz 集群 exporter 未授权：9256 零进程情报（negative）+ /debug/vars 新暴露面（positive）

## negative：别指望 9256 的进程画像

c46qn.top 集群（tz-hk-gf-1/tz-gf-hk-4/tz-hk-gf-3，154.218.0.95/.14、194.41.58.32）的
9256 process-exporter 0.8.7 虽未授权可读 /metrics（7KB），但
`namedprocess_namegroup_*` 全部计数 = 0（仅 namedprocess_scrape_partial_errors 1907/840），
即 **未配置任何进程匹配模板，进程组情报为零**。
对比 KB#502（n47hg.top 集群可读出 caddy/caddy_gate）：**同一 operator 的不同集群配置不同**，
9256 命中后必须先 `grep -c namedprocess_namegroup` 再决定是否值得走进程画像路线。

## positive：直连 exporter 端口时 /debug/vars（expvar）是开的

在 Caddy 反代背后（80/443/5000）测 /debug/vars 是 404/兜底页，但直连 9100/9256 端口
Go expvar handler 默认注册，返回 ~10KB JSON：

```
curl -sS --noproxy '*' http://IP:9100/debug/vars
→ {"cmdline":["/usr/local/node_exporter/node_exporter"],"memstats":{...}}
```

价值：cmdline 直接给出启动参数（本例无敏感参数，但若运维用 flags 传过
--collector.textfile.directory 之外的路径/口令类参数会直接露），memstats 给资源画像。
node_exporter metrics 全文 grep 内网 IP/凭据串（10./172.16-31/192.168./password/token/secret/api_key/Bearer）
→ 0 命中；goroutine?debug=2 全是标准库栈。

## 本集群画像情报（已实测到手）

- tz-hk-gf-1=154.218.0.95：64GB，Ubuntu24.04，6.8.0-147，boot≈2026-10-24
- tz-gf-hk-4=154.218.0.14：64GB，Ubuntu24.04，6.8.0-90，boot≈2026-01-28
- tz-hk-gf-3=194.41.58.32：16GB，Ubuntu22.04，5.15.0-179，boot≈2026-06-06
- 三台 Supermicro/Intel i350 物理机；36 collector 全开但 systemd 未启用、textfile 目录为空。
- 资源消耗面验证：/debug/pprof/profile?seconds=2 → 200/214B/2.5s；heap → 200/78,927B。

## 可利用性判定

全部只读接口，无 RCE CVE → 不构成权限获取路径，产出止于主机画像 + 画像型资源消耗。