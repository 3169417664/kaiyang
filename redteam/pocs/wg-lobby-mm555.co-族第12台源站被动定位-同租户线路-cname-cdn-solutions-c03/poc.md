## 定位法（本条为核心判据）
1) 姊妹租户 CNAME 链定位：WG-lobby 线路子域格式 NNNNNNNN-xxx.mm555.co，xxx=租户代号（同 xxx=同租户线路组=回源同组源站）。找同租户代号的其他线路子域做 DNS 解析（dig +short），未套 CF 的线路 CNAME 链直落 cdn-solutions.co 节点名 → 节点 A 记录即源站 IP。
   实测链：30107071-xy8.mm555.co CNAME c03-02-hh.cdn-solutions.co A 216.250.97.6（dig 2026-11-14 实测）
2) 节点命名规律：cXX[-NN]-ot / cXX[-NN]-hh 成对（ot/hh = 用户端/管理员端两种 vhost 面）。已知对：c01-ot=43.154.41.169、c01-hh=194.29.187.171（8 台池内）；本次新对：c03-02-ot=35.234.13.73、c03-02-hh=216.250.97.6。按编号试探解析 c03-01-hh/c03-01-ot/c03-03-hh 当前为空。
3) 共享默认证书批次指纹：同批部署源站裸 IP:443 default 证书 serial 相同。c03-02 对两台裸 IP:443 均 Serial 5043419034801605476158037469…（FOFA cert 字段），与已知池批次不同 → 用 FOFA ip="<IP>" 取 cert serial 可判部署批次归属。
4) urlscan.io 免 API key 历史扫描：https://urlscan.io/api/v1/search/?q=domain:mm555.co 及 q=ip:<IP> 返回扫描时真实解析 IP/ASN/server/ptr（本次据此拿到 30107071-xy8→216.250.97.6, AS43969 PRINODE AB, HK 标注, nginx/1.18.0 Ubuntu）。
5) FOFA 差集法（i2879 先例）：domain="mm555.co" 全量索引（本次 255 条）非 CF IP 聚类只出已知 9 台 → 第 12 台不在 FOFA 索引内，需靠 DNS CNAME 链+urlscan 历史。

## 负面情报（勿重走）
- CT 日志聚类对 mm555.co 证否：crt.sh 精确查 9299967204-xy8.mm555.co = []，全量 %25.mm555.co 123 条记录 unique names 仅 2 个（*.mm555.co / mm555.co）——全部线路走通配符证书，新线路子域永不单独出现在 CT。
- viewdns.info iphistory 被 CF 挑战挡（Just a moment）。
- cf-ray colo 观察无源站定位价值：curl 目标域 cf-ray=…-LHR，仅反映客户端就近 CF 接入点（anycast），与源站区域无关。

## 新资产指纹（FOFA 2026-11-14）
- 216.250.97.6 (c03-02-hh)：22/80/443 开放，nginx/1.18.0 (Ubuntu)；挂 vhost：6105066456/41633637/87679375-acyl.1580q.com、67090669/2974448970-acyl.yy777.co、30107071-xy8.mm555.co
- 35.234.13.73 (c03-02-ot, GCP)：22/80/443 开放，nginx/1.22.1；挂 vhost：9136426217/39309306-acyl.1580q.com、6884494838/57902265-acyl.yy777.co
- 两台 vhost 全部 -acyl 租户后缀（1580q/yy777 族）+ 30107071-xy8 同目标租户 -xy8。

## 证伪条件
若后续主动 SNI 探活（scope 批准后，kb 7209 判据：curl --noproxy '*' --resolve）对两台以 Host=9299967204-xy8.mm555.co 请求返回 200 空体（=该机未配置该 vhost），则「目标 9299967204-xy8 回源 c03-02 对」判断不成立；此时第 12 台仍可能存在（-xy8 组或有多套源站），需再按同租户其它线路子域解析继续追。