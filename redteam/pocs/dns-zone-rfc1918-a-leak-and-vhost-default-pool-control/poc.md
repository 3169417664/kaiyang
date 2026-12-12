# 公有 DNS 区 A 记录泄露 RFC1918：判定、铺面与假阳性对照

> 开源情报级问题：不需要任何凭据，公网解析器就能把「内网主机名 → 内网 IP」还给你。
> 但它**不是**一个可直接打穿的入口，必须做完第 3 节对照才能写结论。

## 0. 前置

- 任意公网 DNS 出口（本机即可，不需要代理）。
- 本机若使用 fake-ip 型本地代理（Clash/v2ray 等），**所有 curl 必须加 `--noproxy '*'`**，否则域名会被代理改写解析，出现 TLS EOF 或拿到代理页。
- 工具：`dig`(bind9-dnsutils) / `nslookup` / `curl`。

## 1. 确认是「真泄露」而不是本地/分域解析

```bash
ZONE=<target.zone>
SUB=vt-uat.$ZONE

# 主判据：公网解析器
dig +short A "$SUB" @1.1.1.1
# 复核：至少再换两个公网递归
dig +short A "$SUB" @8.8.8.8
dig +short A "$SUB" @9.9.9.9
```

判据：
- **≥2 个公网递归都返回 RFC1918** → 真实配置缺陷（该 A rrset 被写成了内网地址）。
- 只有内网/自建 DNS 返回私网地址 → 是 split-horizon 正常行为，**不算泄露**，不要写进报告。
- 返回的私网段整理：`10/8`、`172.16/12`、`192.168/16`，按段聚合。

排除通配符（很关键，否则整批"命中"全是假的）：

```bash
dig +short A "zzq7k3random$(date +%s).$ZONE" @1.1.1.1   # 期望空
dig +short A "$ZONE" @1.1.1.1                            # 看 apex 有无 *
```

## 2. 批量铺面：把泄露变成内网资产地图

```bash
# subs.txt 一行一个子域（来自 CT 日志 / 字典 / 应用报错里的内部域名）
while read -r h; do
  ip=$(dig +short A "$h" @1.1.1.1 | head -1)
  [ -n "$ip" ] && echo "$h $ip"
done < subs.txt | tee dns_a.txt

# 只看私网落点，并按 /16 与命名前缀聚合
grep -E ' (10\.|172\.(1[6-9]|2[0-9]|3[01])\.|192\.168\.)' dns_a.txt \
  | sort -k2 -V | tee dns_private.txt
```

命名本身就是情报，典型角色：

| 命名片段 | 通常意味着 |
|---|---|
| jenkins / gitlab / sonar / nexus | CI/CD 与制品库（凭据、构建产物） |
| grafana / kibana / prometheus / zabbix | 监控与日志面（常无鉴权） |
| portainer / rancher / k8s / docker | 容器管理面（一旦拿到就是主机控制权） |
| uat / preprod / test / dev | 非生产环境（防护弱、默认口令多） |
| bi / dwh / airflow | 数据仓库与调度（数据面） |

同一 IP 出现在多个名字上（例如 4 个 CI/监控名共用一个地址）⇒ 大概率是内网反向代理/入口机，值得优先猜端口与 vhost。

记录类型旁证（证明只是 A 记录配错）：

```bash
for t in AAAA MX TXT CNAME; do
  echo "== $t"; dig +short "$t" "$SUB" @1.1.1.1
done
dig "$ZONE" SOA +short @1.1.1.1     # 看权威 NS 归属（Azure DNS/Cloudflare/BIND）
```

全 No answer + SOA 指向公有权威 → 该 zone 托管在公网 DNS 商，属于配置错误而非内网专用区。

## 3. 转入口前的对照实验（本条最重要的否证步骤）

拿到泄露子域后，很容易顺手 `curl --resolve` 打目标公网 VIP，看到 302/200 就以为"内网服务可达"。**必须先做 Host 无关性对照**：

```bash
VIP=<public.vip>
LEAK=vt-uat.$ZONE
RAND=zzq7k3nonexistent.$ZONE

# A：用泄露子域当 Host/SNI
curl --noproxy '*' -k -sS --http1.1 --resolve "$LEAK:443:$VIP" -D - "https://$LEAK/" -o a.body
# B：随机不存在 Host 打同一 VIP
curl --noproxy '*' -k -sS --http1.1 --resolve "$RAND:443:$VIP" -D - "https://$RAND/" -o b.body

diff <(sed 's/^Date:.*//' a.hdr) <(sed 's/^Date:.*//' b.hdr) && echo "SAME => default pool"
```

判据：
- 状态行、`Location`、`Set-Cookie`（含 Domain）、body 长度/hash 都相同 → 该 VIP 是**Host 无关的默认池**（反代 default_server / 负载均衡兜底）。泄露的内网 A 记录**没有**换来专用 vhost，不要报"可达"。
- 有稳定差异（不同应用、不同跳转、不同 cookie 名）→ 才存在按 Host 路由的 vhost，可继续打该应用。

注意 `curl --resolve` 端口陷阱：URL 必须显式带 `:443`（或与实际 --resolve 端口一致），否则会静默走真实 DNS，打出"目标有业务"的假象。

## 4. 失败/误判的常见原因

| 现象 | 原因 |
|---|---|
| 所有请求 TLS EOF / 连到 127.0.0.1 | 本地 fake-ip 代理劫持解析，加 `--noproxy '*'` |
| 每个随机子域都"泄露" | `*.zone` 通配 A 记录，改用 apex/SOA 与固定命名判断 |
| 内网解析器给私网、公网给公网 | 正常 split-horizon，不是漏洞 |
| 打了 VIP 全是 200 登录页 | default_server / 泛解析回源，做第 3 节对照 |
| dig 超时 | 出口封 53/UDP，改用 `dig +tcp` 或 DoH（`https://1.1.1.1/dns-query`） |
| A 记录有、连不上 | 私网地址本来就只在目标内网可路由，需 SSRF/跳板才能验证 |

## 5. 这条情报怎么用

1. **SSRF 目标字典**：把 `dns_private.txt` 的 IP:port 组合喂给 SSRF/盲打工具，比盲猜内网段高效得多。
2. **命名 → 服务指纹**：CI/监控/容器面的名字直接决定打哪个默认口令、哪个未授权接口（Grafana / Jenkins / Portainer 各有成熟打法）。
3. **交叉验证**：应用 500 报错里出现的内部域名/URL，可与 DNS 泄露的名字对上，确认微服务调用链。
4. **环境选择**：uat/preprod 通常比 prod 防护弱，优先在其上找默认口令与调试端点。