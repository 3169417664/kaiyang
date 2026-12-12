# mm555.co 白标盘源站族实测面（2026-11-14，US 出口）

## 8 台直连源站（nginx 直达、无 CF，FOFA cert=mm555.co 反查池）
| IP | SSH banner | nginx | FOFA 已知 vhost | US出口 geo 实测 |
|---|---|---|---|---|
| 43.154.41.169 | OpenSSH_8.9p1 Ubuntu-3ubuntu0.13 | 1.18.0 | 49184475-yd8(管理员登录), c01-ot.cdn-solutions.co | 403/11566B geo页 |
| 101.32.58.61 | OpenSSH_8.9p1 Ubuntu-3ubuntu0.13 | 1.18.0 | 7719852545-bj2(用户), 3426240518-ruj(用户), 17766256-ruj(管理员) | 403/11566B |
| 194.29.187.171 | OpenSSH_8.9p1 Ubuntu-3ubuntu0.18 | 1.18.0 | 66758229-yd8(管理员), c01-hh.cdn-solutions.co | 403/11566B |
| 103.73.67.194 | OpenSSH_9.6p1 Ubuntu-3ubuntu13.20 | 1.24.0 | 80663048-ruj(管理员), 2681514059-ruj(用户), na81.01transport.com | 403/11566B |
| 34.80.238.21 | OpenSSH_9.2p1 Debian-2+deb12u10 | 1.22.1 | 82398698-gn(管理员), c12-ot.cdn-solutions.co | 403/11566B |
| 216.250.97.135 | OpenSSH_8.9p1 Ubuntu-3ubuntu0.18 | 1.18.0 | 2788622838-faz(用户) | 403/11566B |
| 216.250.96.42 | OpenSSH_8.9p1 Ubuntu-3ubuntu0.18 | 1.18.0 | 5905866590-bl0(用户) | 403/11566B |
| 194.29.187.202 | OpenSSH_8.9p1 Ubuntu-3ubuntu0.18 | 1.18.0 | 7615844955-xx(用户,FOFA陈旧) | 200/0（唯一不回geo页） |

## 关键结论
1. 对外服务面：每台仅 22/80/443。naabu 聚焦 ~75 端口（含 3389/3306/6379/8000-9010/9090/9200/27017 等）×8 台 @60pps 零新增。
2. 8 台返回同一张 LE 泛证书：CN=mm555.co, SAN=*.mm555.co+mm555.co, LE YE2, 至 2026-12-20 → 模板化网关，证书无法区分线路；cert="某具体线路子域" 反查永远 0 命中。
3. geo 拦截按已配置 vhost 触发：未配置 Host 一律 default server 200/0（text/plain, CL=0, HSTS max-age=7200）。伪造 XFF 无效（按 TCP 对端）。
4. 目标线路 9299967204-xy8 的 vhost 不在 8 台任一上（全 200/0）→ 真实回源源站为第 9 台或 CF 侧 Host 改写，被动 FOFA（cert/host/domain 三查全 0）无法定位。
5. 194.29.187.202 业务已清空：所有 Host/路径（含 /hall/api、/index.html、/favicon.ico）一律 200/0，80→301→443。
6. 负面：SSH 版本全部在 regreSSHion(CVE-2024-6387) 修复版本之后（Ubuntu22.04 ≥3ubuntu0.10、24.04 ≥3ubuntu13.3、Debian12 ≥deb12u3），该路线证否。
7. 103.73.67.194 FOFA 历史索引过 53(DNS)/110(squid3.4.8)/465(ESMTP tls-tunnel)/500(IKEv2)/1701(L2TP)/1723(PPTP)——本出口实测 110/465 已不可达（ACL 仅运营商网络或已下线）；若从目标内网可达，VPN+老 squid 是高价值跳板面。
8. 新基础设施域名（被动情报）：cdn-solutions.co（c01-ot/c01-hh/c12-ot 挂在 3 台源站）、01transport.com（na81 挂 103.73.67.194）；dz166api.com 为同款线路域（1265407353-faz 在线套 CF，faz 码与 216.250.97.135 共享）；noc-internal.com FOFA 零测绘面。

## 复测要点（务必遵守）
- 直连源站 curl 必带 `--noproxy '*'`：走记录代理会 000/11s 全超时（污染结论）；nc 不吃代理可作对照。
- 低速：8 台 geo 复测每台间隔 ≥3s；naabu -rate 60 -c 2。
- 证书对比命令：`openssl s_client -connect IP:443 -servername HOST </dev/null | openssl x509 -noout -subject -ext subjectAltName`