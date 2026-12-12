# 钱小乐/数融贷数据面主机全景（被动测绘，2026-11-11 实测）

## ① smartalk.com.cn = 47.94.236.251（关键核实）
- nslookup smartalk.com.cn / www.smartalk.com.cn → 47.94.236.251（ToneThink/UltraCRM 主机，FTP uftp/ultratel 立足点、getAiQaInfo 注入通道所在）。
- FOFA domain="smartalk.com.cn" 8 条全落 47.94.236.251：
  - :9000 MinIO Browser（nginx/1.13.0，=已证匿名 ListBucket 的 default 桶）
  - :5083 "ATClient 客户端开发手册"（docsify 文档站=话务员坐席客户端 SDK 手册，佐证 smartalk=客服软电话产品）
  - :5053（Set-Cookie SESSIONID_5053，Access-Control-Allow-Origin:*，未知服务）
  - :80 "Welcome to nginx!"（nginx/1.10.3 Ubuntu）
- 结论：smartalk.com.cn = 钱小乐客服/CRM 外包方服务端域，与 CRM 侧（UNAME/ADDRESS 结构空、无身份证列）同源；**不是贷款权威数据源**。

## ② 贷款/信用数据面集群（cert="shurongdai.cn" 380 资产）
生产两套出口：源站 **103.41.0.227**（无 WAF，BrWeb 直连+Host 头可达）与 WAF **120.133.61.170**（m5 拦截 403）。多数 WAF 出口域可用 `curl -sk https://103.41.0.227/ -H "Host: <域>"` 直连绕过（同 kb 570/582）。
权威贷款 PII 候选入口（意图目标"能权威提供姓名/身份证/地址的未覆盖入口"）：
- **loan.shurongdai.cn**（103.41.0.227，实测 200 env=production，350B 前端壳=生产贷款后端，**存活**）
- **pluto.shurongdai.cn**（103.41.0.227，/v1/idcard/info、/v1/bankcard/get/bind/list）
- **crmapi.shurongdai.cn**（502=路由在但上游 down）、**credit.shurongdai.cn**（502）
- **mprs.shurongdai.cn**（200 title=百融云创=百融征信前端，**存活**）
- cardimg / src / datascience / aloan / largeloan / plutus / mars / venus / apollo / jupiter-web / moon / luna / nept / hera / ares / zeus / bipublic / quickbi / codepush(CodePushServer) / sentry(错误追踪可漏数据) / mdp / armani
营销/短信/采集侧：marketapi(2)(150.139.247.x 端口群)、sms、sender、collect、ntfs(投放系统)、getmoney(openresty)、wxapi、coocapi。

## ③ staging/test 与环境泄露
- qa.shurongdai.cn(103.41.0.227)、sandbox(103.41.0.227)、k8s-test(120.133.61.169)、stage1/d1/dym/dymapi(175.25.16.36 全 403 cy/daily 白名单)、checkapp(175.25.57.89)、dymcheckapp(120.133.60.204 404)、gbs/gbsapi(175.25.22.228)、fdfsdaily。
- **内网子网 DNS 泄露**：grafana.shurongdai.cn→172.18.34.99、tools/flyoverdaily.shurongdai.cn→172.18.34.100（公网权威 DNS 直接返回私网 A 记录，揭示内部 172.18.34.x 网段）。

## ④ 同证书关联主体（待规划者裁决范围）
qxl.tjlepu.com / tjlepu.com（175.25.16.53，qxl=钱小乐疑似关联法人）、xiaqiu.cn（test.turtle/vpn→175.25.16.36）、yun300.cn。

## 复用要点
1. 判断贷款/CRM 数据面：源站 103.41.0.227 + Host 头直连，200 且有真实 title（env=production/百融云创）为存活后端；502=路由在但上游 down；4208B "系统升级中" SPA 兜底=路径不存在/未部署。
2. smartalk.com.cn 服务端口 9000/5083/5053/80 已探明，勿重复。
3. 权威 PII 入口优先打 loan.shurongdai.cn 与 pluto.shurongdai.cn（走源站直连绕 WAF）。