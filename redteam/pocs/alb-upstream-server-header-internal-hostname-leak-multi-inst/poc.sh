### 复现记录（2026-11-12 19:54–19:58，curl 8.18.0，直连 --noproxy '*'，串行）

# 主判据：apex IP A → Go 上游 404 回显内网主机名
$ curl -sk --noproxy '*' --resolve vaultmoney.io:443:15.197.225.128 -A "$ARTEX_UA" -D - -o /dev/null "https://vaultmoney.io/zzqabc"
HTTP/1.1 404 Not Found
Content-Length: 143
Content-Type: text/html; charset=utf-8
Server: ip-100-74-5-59.eu-west-2.compute.internal

# 换另一个 apex IP → 落到另一台后端
$ curl -sk --noproxy '*' --resolve vaultmoney.io:443:3.33.251.168 -A "$ARTEX_UA" -D - -o /dev/null "https://vaultmoney.io/zzqabc"
HTTP/1.1 404 Not Found
Content-Length: 143
Content-Type: text/html; charset=utf-8
Server: ip-100-74-4-98.eu-west-2.compute.internal

# 阴性对照：ALB 自身兜底（白名单外单段路径）→ 0 字节 + awselb/2.0，无内网名
$ curl -sk --noproxy '*' -A "$ARTEX_UA" -D - -o /dev/null "https://vaultmoney.io/zzq-nonexistent-9137"
HTTP/1.1 404 Not Found
Content-Length: 0
Server: awselb/2.0

# 40+ 发累积后去重，得 7 个后端实例（全部 100.74.0.0/16，region eu-west-2）
$ grep -rhoE 'ip-100-74-[0-9]+-[0-9]+' out/ | sort -u
ip-100-74-4-98
ip-100-74-4-107
ip-100-74-4-125
ip-100-74-4-155
ip-100-74-5-25
ip-100-74-5-59
ip-100-74-5-72

### 结论与影响
- 泄露面 = (a) 后端实例精确内网 IP 与数量（集群规模可推算）(b) 全部后端所属 AWS region (c) AWS 内网 DNS 命名规范 ip-<a>-<b>-<c>-<d>
- 归属判定：ALB 自身响应为 awselb/2.0 且不泄露 ⇒ 该 Server 头由 Go 上游显式设置且未被 ALB 覆写
- 利用方向：内网横向目标选择（SSRF 打 100.74.x.x 段）、云环境资产测绘、以实例数为基线的集群识别
- 定级 low：纯信息泄露，无凭据、无状态影响，但可显著缩短后续横向的探测成本