# WG-lobby mm555 集群姊妹 zone 免 CF 判据层定性（task23 i2893 实测）

## 集群封锁分层模型（实测归纳）
1. CF zone challenge 层：mm555.co 主 zone = Managed Challenge 全拦（403+cf-mitigated:challenge）；**yy777.co / dz166api.com zone = 无 challenge**（CF 纯反代，403 也直接透传源站响应）。
2. 源站 geo 中间件层（全集群同套）：403 页 11566B md5=9eab4369c0f135f2479d022a2226e83b，文案「访问地区受限/暂时不能在您所在的地区提供服务」，**服务端渲染回显请求方 IP+Country**；经 CF 时取 CF-Connecting-IP（真实客户端 IP），直连时取 TCP 对端 → 两种路径都不可头伪造。
3. 源站 IP 黑名单层（登录失败拉黑，见 finding 2888）：「多次登录失败…已被限制」变体页（11521-11524B）。

## 判据层定位方法（变量矩阵，每组≤5、2s 间隔）
- UA 5 变体（完整Chrome/Googlebot/裸Mozilla/curl/空）、Accept-Language 3（zh/en/km）、Referer 2、路径 5（/、/index.html、/hall/、/hall/api/gohal/getSysInfo、随机404）→ 全部 403/11566B 零分化 = 排除 ACL/UA 规则层，geo vhost 全路径一刀切（业务 API 无豁免、x-version 头无关）。
- 伪造头判据：CF-IPCountry/XFF 被忽略；**CF-Connecting-IP 手动传入 → CF 边缘 403 17B "error code: 1000"**（CF 拒绝客户端伪造其头，本身可作为「在 CF 后面」的探针）。

## 复用要点
- 出口侧解决（非 geo 封锁区真实出口）后：yy777/dz166api 线路 curl 直达业务面，**无需过 turnstile**（与 mm555 主域的关键差异）；dz166api.com 是 API 域（/hall/api BFF 网关，WG-lobby siteCode 白标、x-version 头规则见 wg-lobby-hall-* 弹药），为 bet/order/changePass 业务链最短通道。
- 证伪条件：若三域任一返回出现 cf-mitigated: challenge 或 403 体积≠11566B（如 552B openresty），说明 zone/网关策略已变更，需重测定性。
- 历史 hint 2882 的「openresty 552B 403」未复现（traces 无原始报文），疑为早期对源站 IP+Host 直探的网关行为，与经 CF 路径不同。