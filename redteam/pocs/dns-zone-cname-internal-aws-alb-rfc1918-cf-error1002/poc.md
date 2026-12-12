# 公网 DNS 区 CNAME → 内部 AWS ALB 名 + RFC1918：判定与「边缘不可达」否证

> 与 kb `dns-zone-rfc1918-a-leak-and-vhost-default-pool-control`（kb#523）互补：
> 那条讲「A rrset 直接写成私网地址 + 反代默认池对照」；
> 本条讲 **CNAME 指到 internal-*.elb.amazonaws.com 并跟出私网 A**，
> 并且泄露面挂在 Cloudflare 后面时如何用 **error code 1002** 证明公网打不到。

## 0. 前置

- 任意公网 DNS 出口：`dig`（bind9-dnsutils）或 DoH（`https://1.1.1.1/dns-query`，本机 UDP/53 被封时）。
- 本机若跑 fake-ip 型代理（Clash/v2ray 等），所有 `curl` 必须 `--noproxy '*'`，否则域名被改写解析，出现 TLS EOF 或代理页。
- 无需任何凭据。

## 1. 定性：先看 CNAME，再看 A

```bash
ZONE=<target.zone>
S=grafana.$ZONE

dig +short CNAME "$S" @1.1.1.1
# internal-work-software-alb-63586300.us-east-1.elb.amazonaws.com.

dig +short A "$S" @1.1.1.1
# 10.0.5.67
# 10.0.1.169
```

判据（两条任一成立即算泄露，两条同时成立最完整）：

1. **CNAME 指向 `internal-<app>-alb-<id>.<region>.elb.amazonaws.com`** —— AWS 内部 ALB 的命名规范直接暴露了业务名、区域和负载均衡器 id（同一组织内还可据此推测其它 ALB）。
2. **A 记录落 RFC1918**（`10/8`、`172.16/12`、`192.168/16`）—— 暴露内网网段与 AZ 分布（同一个 ALB 给两个 10.0.x 地址 = 双 AZ）。

## 2. 排除 split-horizon 与通配符（不做这两步会写出一堆假阳性）

```bash
# 两个以上公网递归必须给同一私网 rrset
for r in 1.1.1.1 8.8.8.8 9.9.9.9; do echo "== $r"; dig +short A "$S" @"$r"; done

# 通配符对照
dig +short A "zzq7k3$(date +%s).$ZONE" @1.1.1.1     # 期望空
dig +short SOA "$ZONE" @1.1.1.1                      # aron.ns.cloudflare.com. cleo.ns.cloudflare.com.
```

- 只有内网/自建 DNS 返回私网 → 正常 split-horizon，**不记漏洞**。
- 任意随机子域都有返回值 → `*.zone` 通配，改用固定命名与 apex 判断。

## 3. 批量铺面：把泄露变成内网资产地图

```bash
while read -r h; do
  cn=$(dig +short CNAME "$h" @1.1.1.1 | tail -1)
  ips=$(dig +short A "$h" @1.1.1.1 | tr '\n' ' ')
  [ -n "$ips" ] && echo -e "$h\t$cn\t$ips"
done < subs.txt | tee dns_map.tsv

# 只看私网落点
grep -E '10\.|172\.(1[6-9]|2[0-9]|3[01])\.|192\.168\.' dns_map.tsv | sort
```

聚类要点：

- **同一个 internal-* ALB 名下挂多个工具名**（grafana / jenkins / sonarqube / rabbitmq）⇒ 一台入口 LB 后面是整排内部工具，值得优先打。
- 只有 prometheus / alertmanager 给单个 10.0.x ⇒ 独立实例，通常无鉴权。
- 10.0.1.x 与 10.0.5.x 并存 ⇒ 两个子网/AZ，记录网段划分。

命名 → 角色（同 kb#523）：jenkins/gitlab/sonar = CI 与制品；grafana/prometheus/alertmanager = 监控（常无鉴权）；rabbitmq = 消息中间件（管理台 15672 默认 guest/guest）。

## 4. 关键否证：Cloudflare 边缘不转发私有源站

泄露 ≠ 可达。必须验证一次公网边缘：

```bash
# 取该子域的 CF 边缘地址（dig 到的公网 A，若不是 104.18/172.6x 段说明未走 CF 代理）
dig +short A grafana.$ZONE @1.1.1.1

curl -sk --noproxy '*' -o /dev/null -D - \
  --resolve "grafana.$ZONE:443:<CF_EDGE_IP>" \
  "https://grafana.$ZONE/api/health"
```

实测回显：

```
HTTP/2 403
server: cloudflare
content-type: text/plain

error code: 1002
```

判读：

- **`error code: 1002` + `server: cloudflare`** = CF 侧拿到的源站是私有/不可路由地址（CNAME 到 internal ALB），拒绝转发。此时结论只能是「内网拓扑泄露」，**不能**写「内网服务公网可达」。
- 同时验证内网侧确实不可直达：`timeout 5 bash -c '</dev/tcp/10.0.1.169/443'` → 超时（预期）。
- 若某子域不是 1002 而是正常业务响应 → 该 host 走了公网源站，应转向常规 vhost/应用测试，不要与泄露面混在一起报。

## 5. 定级与升级路径

- 单独成立：**medium**（无凭据即可拿到内部网段、ALB 名、服务命名，属于基础设施信息泄露；不直接给权限）。
- 升级为 high 的条件：目标同时存在 SSRF/盲打内网的能力 —— 此时这份清单直接就是目标字典，且 ALB 按 Host 路由，用泄露域名当 Host 头可一次命中正确后端，无需猜端口。
- 注意 ALB 行为：打内部 ALB 的 HTTPS 时 **SNI 与 Host 必须是泄露域名**，否则落到默认规则（404 或固定后端），会被误判成"服务不存在"。

## 6. 失败/误判常见原因

| 现象 | 原因 |
|---|---|
| 所有请求 TLS EOF / 连到 127.0.0.1 | 本地 fake-ip 代理劫持解析，加 `--noproxy '*'` |
| 每个随机子域都"泄露" | `*.zone` 通配 A 记录 |
| 内网解析器给私网、公网给公网 | 正常 split-horizon，不是漏洞 |
| 只看到 CNAME 没有私网 A | 仍算泄露（内部 LB 名），单独记录即可 |
| `--resolve` 后拿到 403/1002 就断言"存在漏洞且可打" | 1002 恰恰证明公网不可达，降级为信息泄露 |
| `--resolve` 静默走真实 DNS | URL 必须显式带 `:443` 且与 `--resolve` 端口一致 |
| dig 超时 | 出口封 53/UDP，改 `dig +tcp` 或 DoH |