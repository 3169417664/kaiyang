## 判定法（2026-11-14 实测，thrill 任务 2663 IOC 线）

**背景**：FOFA `cert="thrill.com" && title="Rancher"` 命中 8 个裸 IP:443，上轮以为 SAN 含 core.prod.layer1.thrill.com / vault.prod.layer1.thrill.com = thrill 基础设施外泄。

**实测结论：证伪，是蜜罐农场**
- 5 IP 在线真 Rancher：`/`→302 location:/dashboard/、`/ping`→pong、`/v3`→401 {"message":"Unauthorized 401: must authenticate"} + 头 x-api-cattle-auth:false、`/dashboard/`→2487B 官方前端 title=Rancher
- 但证书 SAN 数千条被 coinbase/kucoin/baidu/bitmex/shopify/perplexity/ticketek 互不相干域名污染——k3s dynamiclistener 把**任何来访 TLS SNI 永久写进证书 SAN**，thrill 主机名在 SAN 里只证明「曾有扫描者用 thrill 域名当 SNI 探过」（FOFA 爬虫/我方探测自己就会写入），归属证据力为零
- 三张不同 dynamiclistener CA（@1748261980/@1751018382/@1752473256）= 至少三个集群统一部署
- 蜜罐铁证：SAN 含嵌来访 IP 的 canary `arl-control-<hex>-<来访IP>-443.invalid`（18.233 证书含指向 18.214.240.252/34.200.81.59 的 canary，54.76 证书含指向 52.208.131.107 的 canary）、`baseline-<hash>.bitmex/perplexity/shopify/ticketek`、`base-probe.invalid`、`codex-attribution-control.invalid`、`control-*.origin-recon.invalid`、`oast.*`（Burp Collaborator 域）
- 8 中 2 个 FOFA 快照过期：18.100.206.53→Amazon 证书 *.eu-south-2.es.amazonaws.com、34.200.81.59→*.us-east-1.cloudsearch.amazonaws.com；18.214.240.252 TLS 握手超时已死

## 判据速查（遇到 cert 测绘命中 k3s dynamiclistener 时）
1. SAN 主体域名与目标无关（跨行业污染）→ SNI 吸收伪影，归属线作废
2. SAN 含 `.invalid` 保留 TLD / oast.* / baseline-* / arl-* / 嵌来访 IP 的域名 → 蜜罐/反测绘 canary，停止交互
3. cert="X" 测绘快照必须当场重拉证书核验——快照过期率高（本例 2/8 已变 AWS 托管服务）
4. 附带情报：SAN 池坐实 thrill 内部命名规律 `<实例>.<子系统>.<env>.layer1.thrill.com`（a/int/x·core.prod、api/b·vault.prod），可作 thrill 真实基础设施 DNS/CT 反查字典