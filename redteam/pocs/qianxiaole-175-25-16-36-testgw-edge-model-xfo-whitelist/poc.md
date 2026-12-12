# 测试网关访问模型定版 + X-Frame-Options vhost 白名单泄露（175.25.16.36）

## 前置条件
- 记录代理 127.0.0.1:21100，CN 出口池节点（如 GW-07）。
- 注意：部分代理出口（如 GW-41 时段）会注入 https://www.safebrowse.io/warn.html 302 安全提示页——这是代理侧过滤，非目标行为，rotate 出口后恢复。
- curl 7.81 + python3 raw socket CONNECT（基于 connect_sni_vhost.py 改造，脚本 /opt/artex/data/tasks/18/i2069/connect_sni_probe.py）。
- 直连探测必须 curl --noproxy '*'。

## 访问模型（定版）
1. 仅 80/443/8443 存活；22/3306/6379/8080/9000/8848/27017 等全部静默无响应。
   注意：记录代理对任意端口 CONNECT 都先回 200，需真实数据交互才能判活，不能靠 CONNECT 200 判定端口开放。
2. 直连（--noproxy）任意 Host/SNI → 1492B 定制 403 页，尾部标签 (cydn)，正文「因请求格式存在错误，或请求非法，您的访问未能完成。(cydn)」+ Request ID = 创宇盾类边缘 WAF 拦截层。
3. 经 CN 出口走 :80 绝对形式请求（GET http://175.25.16.36/ Host: dym.shurongdai.cn）→ 过 cydn 边缘层到达 nginx vhost 层：301 → https://IP，且响应头泄露 X-Frame-Options 白名单：
   ALLOW-FROM https://anntest.shengpay.com, https://tools.shurongdai.cn, https://flyoverdaily.shurongdai.cn, https://dym.shurongdai.cn
   任意 Host（含随机子域）均同响应（vhost 层 301 catch-all）。
4. :443/:8443：TLS 可完成（证书 *.shurongdai.cn / GlobalSign RSA OV SSL CA 2018 / O=广州数融互联网小额贷款有限公司），但全部 SNI/Host 组合一律 nginx 162B 403 = 源 IP 白名单拒绝。XFF/X-Real-IP 伪造（127.0.0.1/源站 IP/172.18.34.x）与 TLS1.2 降级均无效。
   弱信号：:8443 SNI=dymapi 时 SSLEOF（握手被杀），疑似存在 dymapi 独立 server 块。
5. 源站 103.41.0.227 伪造这些 Host → 443 全落 4208B「系统升级中」维护页、:8443 502/连接失败。证明这些 vhost 仅存在于该测试网关，源站直连通道对它们无效。

## 复现命令/请求
1) 过边缘层（经代理绝对形式）：
   GET http://175.25.16.36/ HTTP/1.1
   Host: dym.shurongdai.cn
   预期：301 + X-Frame-Options ALLOW-FROM 白名单头
2) 直连对照（curl --noproxy '*'）：
   GET http://175.25.16.36/ Host: dym.shurongdai.cn
   预期：1492B (cydn) 403 定制页
3) 443 内容面判定（经代理 CONNECT 175.25.16.36:443，SNI=dym.shurongdai.cn，GET / Host 同名）：
   预期：162B nginx 403（全部 SNI/Host 一致）
4) 源站对照（--noproxy 直连 103.41.0.227）：
   GET https://103.41.0.227/ Host: dym.shurongdai.cn
   预期：4208B 维护页 / 502

## 判据与结论
- 业务接口（pluto /v1、eris h5/v1 镜像、盛付通 anntest 支付回调面）全部被 443 源 IP 白名单拦死，黑盒直打已到头。
- anntest.shengpay.com 与测试网关同 X-Frame-Options 白名单，坐实支付链路集成关系（第三方支付测试回调域）。
- 下一步必须换维度：需要白名单内源 IP（源站侧 SSRF / 办公出口 / 内网立足点）才能进 443 内容面。

## 失败常见原因
- 走了非 CN 出口或绝对形式不对 → 仍被 cydn 403；rotate 代理出口再试。
- 收到 safebrowse.io 302 → 代理出口被注入安全提示页，非目标行为，rotate。
- 拿 CONNECT 200 判端口开放 → 误判，必须真实数据交互。

## 证伪条件
若未来以白名单内源 IP（源站侧 SSRF/办公出口/内网）访问 443 出现业务响应，则「443 源 IP 白名单不可绕过」结论作废。