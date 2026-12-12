## 探测结果（2026-11-14，i2815）
engine-webhooks.tinycos.work（ELB nginx-engine-f91027b61077ca91.elb.eu-west-1 → 34.246.159.67/54.195.4.26）：
- :443 双节点：GET / 、随机路径、/actuator/health、/swagger-ui.html、10 个候选回调路径 GET（/health /webhook /webhooks /webhooks/praxis /praxis /praxis/callback /praxis/notify /callback /notify /api/webhooks/praxis）、14 个候选 POST 空体（另加 /v1/webhooks /api/webhook /webhook/praxis /payments/callback /hooks/praxis）、Host 变体（engine-webhooks.thrill.com / api.thrill.com）→ 共 26 发全部 byte-identical nginx 默认 404（548B，MSIE padding 注释），无 Server 头，无 vhost/方法/路径分化
- :80：502 Bad Gateway + Content-Length:0（直连与代理池出口一致，路径无关）→ HTTP 监听上游死/未配置
webhooks.tinycos.work（ELB nginx-webhooks-c7cf3ae6ba953d4a.elb.eu-west-1 → 52.51.108.168/54.195.169.169）：
- 本机直连 IP：443+80 全端口 TCP 静默（SG 过滤）
- 经代理池出口 GW-48：80 活 → 502 空体（random//health//webhook//praxis/callback 路径无关）；443 因记录代理 CONNECT TLS 全局故障不可测（对照 example.com/api.thrill1111.com 同样 EOF）
前端 463 chunk（/tmp/thrill/js 171 + i2763/chunks 292）grep webhook|callback|notify|praxis|securedepositform 字面量：0 命中 → 回调路径纯后端，客户端不可还原

## 证伪条件（阴性成立边界）
1. 若真实回调路径为带随机 token 的深路径（如 /v1/hooks/{uuid}、/engine/{provider}/{id}），404 阴性不排除其存在——缩小猜测面需 Praxis 商户后台 notify URL 配置或服务端配置/源码
2. webhooks:443 从池出口的行为未测（环境阻断）；若记录代理 TLS 恢复，1-2 发即可补测
3. 80 端口 502 为上游死的统一表现；若未来恢复需重跑路径探测
4. staging 构建若含 webhook 路由配置（#2812/#2814 线），路径可还原，本阴性作废

## 下一步线索（交规划者）
- webhooks ELB SG 只放行特定源（本机 IP 全端口被滤、池出口 80 通）→ 该主机疑似只对内部/支付通道服务开放
- thrill.com 变体（engine-webhooks.thrill.com → Azure 108.133.187.5，503 无健康目标，i2810 记录）与 tinycos.work 变体双品牌并存，不在本意图 scope
- tinycos.work 根域 MX=Google Workspace + url9452.sendgrid 追踪域（i2800）→ 注册/OTP 邮件基础设施同属运营方，正交侦察面