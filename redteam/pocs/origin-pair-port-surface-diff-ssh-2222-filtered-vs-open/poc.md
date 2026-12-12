# 回源承载对双 IP 端口面差异取证（OpenSSH 2222 vs filtered）

## 结论（本实例）
同一 CDN 回源集群的两个承载 IP，网络层暴露面不一致：

| 目标 | 2222/tcp | 22/3306/6379/8848/9848/2181/9200/8080-8090 |
|---|---|---|
| 45.192.215.124 | **open**（OpenSSH 9.2p1 Debian 2+deb12u3，仅 publickey） | 全部 filtered |
| 161.248.15.48 | **filtered**（3/3，5.00s TIMEOUT 静默丢弃） | 全部 filtered |

两 IP 同源旁证：`gw.apiw8zy6.com → 869b4a4d.91ztq.com → gbf0ae8.cdn.91ztq.com → {45.192.215.124, 161.248.15.48}`；
`gwcn2.aolantu.cn → bad7eb62.91ztq.com → 同一 gbf0ae8 → 同一对 A`；两 IP :443 出示同一张证书
`CN=gw.apiw8zy6.com`（Let's Encrypt YR2，2026-09-14 ~ 2026-12-13）。

**能力边界（别夸大）**：该 SSH 仅开放 `publickey`，无口令认证面；零凭据只能到 TCP 握手 + banner 层，
`ssh -o PreferredAuthentications=none` 回 `Permission denied (publickey)`。本条的产出是「暴露面与部署不一致」，
不是「拿到了主机」。且该 IP 经 CDN 链承载，可能是 CDN 承载节点而非业务宿主机，RDAP 仅显示
AFRINIC 分配段（45.192.0.0-45.222.255.255）/ APNIC NETFORGE-MY（161.248.15.48），**未取到与目标主体的直接归属证据**。

## 1. 端口集单遍扫描（原始命令）
```bash
IP1=45.192.215.124; IP2=161.248.15.48
nmap -Pn -sT -n --max-rate 20 --max-retries 1 \
  -p 22,2222,3306,6379,8848,9848,2181,9200,8080-8090 $IP1 $IP2
```
实测回显（摘要）：
```
45.192.215.124: 2222/tcp open  (其余 22/2181/3306/6379/8080-8090/8848/9200/9848 全部 filtered)
161.248.15.48 : 19/19 filtered（含 2222）
2 hosts up, 7.42s
```
用 `-sT`（TCP connect）而非 SYN 扫描：避免中间设备对原始 SYN 与 connect() 区别对待，
也避免本机无 raw socket 权限时出现「全部 filtered」的假象。

## 2. 阳性对照（这一步不能省）
```bash
nmap -Pn -sT -n --max-rate 20 --max-retries 1 -p 80,443 $IP1 $IP2
nmap -Pn -sT -n --max-rate 20 --max-retries 1 -p 22,443 github.com
nmap -Pn -sT -n --max-rate 20 --max-retries 1 -p 3306,6379 1.1.1.1
```
实测：
- 两目标 IP 的 80/443 → 4/4 open（http/https），证明到目标的路径通；
- github.com(140.82.114.4) → 22 open ssh、443 open https，证明我方出口没封 22；
- 1.1.1.1 → 3306 filtered、6379 filtered，与目标同形，证明 `filtered` 是真实丢包而不是扫描器/本机故障。

三组对照全绿后，`filtered` 结论才可用。

## 3. 服务定性
```bash
nmap -Pn -sT -n -sV --version-light -p 2222 $IP1
printf '' | timeout 5 bash -c 'exec 3<>/dev/tcp/'$IP1'/2222; head -c 64 <&3'
ssh-keyscan -p 2222 -T 5 $IP1
```
实测：
```
2222/tcp open  ssh  OpenSSH 9.2p1 Debian 2+deb12u3 (protocol 2.0)
Service Info: OS: Linux; CPE: cpe:/o:linux:linux_kernel
原始 banner: SSH-2.0-OpenSSH_9.2p1 Debian-2+deb12u3
ssh-keyscan: ssh-rsa AAAA...(4096) / ecdsa-sha2-nistp256 / ssh-ed25519 三把主机密钥
```

## 4. 认证面判定（决定是否还有下一步）
```bash
nmap -Pn -sT -n -p 2222 --script ssh-auth-methods --script-timeout 25s $IP1
ssh -p 2222 -o PreferredAuthentications=none -o StrictHostKeyChecking=no probe@$IP1
```
实测：
```
ssh-auth-methods: Supported authentication methods: publickey      # 唯一方式，无 password
probe@45.192.215.124: Permission denied (publickey)
```
→ 弱口令/喷洒路线在**认证方式层**就关闭了，不要浪费配额去跑字典。

## 5. 稳定性复测（区分开放 vs 偶发）
```bash
for i in 1 2 3; do
  nc -z -w4 $IP1 2222; echo "A rc=$?"
  nc -z -w4 $IP2 2222; echo "B rc=$?"
  sleep 5
done
```
实测 3 轮（14:42:08 / 14:42:22 / 14:42:37Z）：
- `45.192.215.124:2222` → 3/3 `Connection ... succeeded!`
- `161.248.15.48:2222` → 3/3 no-connect，`socket connect 5.00s TIMEOUT`（静默丢弃，非 RST —— RST 会立刻返回）

socket 时序：A:2222 OPEN 0.19s×2；A:22 / B:22 / B:2222 / 两 IP:3306 全部 5.00s TIMEOUT。

## 判据清单（全部成立才算本条命中）
1. 两台/多台回源承载 IP 经 DNS CNAME 链与同一张证书被证同属一个回源集群；
2. 同一端口集扫描下，一方 open、另一方 filtered，且差异端口可重复（≥3 轮）；
3. 有阳性对照（目标 Web 端口 + 外部主机 + 同形 filtered 参照）排除本地出网故障；
4. open 端口有真实应用层 banner（此处 SSH-2.0-…），不是中间设备伪造 SYN-ACK。

## 常见假阴性 / 误判
- **走平台 mitm 代理做端口扫描**：代理常把非 80/443 全挡，得到「全 filtered」。必须 `--noproxy '*'` 直连。
- **只扫一遍就下结论**：CDN 承载节点可能有健康检查/临时放行。至少 3 轮、间隔数秒。
- **把 open 当可利用**：本例无口令面，仅 publickey。要写清「暴露 ≠ 可进入」，否则定级虚高。
- **归属误判**：CDN 回源 IP 不等于客户业务宿主机。RDAP/WHOIS 只说明 ISP 分配段，不构成主体归属证据。

## 证伪条件
- CDN 侧后续关闭 2222 或加白名单 → 本条归零；
- 若 2222 实为 CDN 厂商自身运维跳板（不属目标主体）→ 主体归属需降级；
- 若在另一台 IP 上测出 2222 开放（当前 3/3 filtered + 5s 超时）→「两台网络层异构」不成立。

## 原始产物
nmap/nc/ssh-keyscan/openssl 全量输出：scan_target.txt、scan_ctl_80_443.txt、scan_ctl_github.txt、scan_ctl_1111.txt、
scan_2222_sv.txt、scan_ssh_auth.txt、scan_ssh_algos.txt、nc_2222.txt、ssh_hostkey.txt、tls_cert.txt、logB.jsonl。