第12台源站被动定位差集结论（意图 2926 执行，2026-11-15，全程零主动发包）：

1. **crt.sh 证否**：mm555.co 与 cdn-solutions.co 全库仅 4 张泛解析通配证书（*.mm555.co ×2、*.cdn-solutions.co ×2，LE E5/E6/CF，至 2026-09 止），租户线路（NNNNNNNNN-xxx 形态）从未进 CT——CT 日志对租户级/IP 级定位零增益。
2. **FOFA 差集**：cert="mm555.co" 39 条、domain="mm555.co" 非 CF 21 条、domain="cdn-solutions.co" 10 条——直连源站 IP 集合 = 已知 8 台 + 43.129.180.233 + 候选 c13-hh(103.73.67.77)/c15-ot(43.129.96.26)，**无第 12 台新 IP**。
3. **被动 DNS 新突破（本轮核心产出）**：按 cNN-ot/hh 命名规律 dig 公共解析，集群实为 c01-c16 共 28 个节点 IP，其中 19 个为任何既往任务未登记的新 IP（已 insert_assets id 6634-6656，图谱见 kb 7229）；c02 无记录、c03-02 为 c03 多实例、c08/c14/c15 ot=hh 同 IP。
4. **目标落点最优解不变**：c03-02-hh=216.250.97.6（finding 2909 dig+Host 碰撞+urlscan 2026-11-12 三重佐证）；ot 面 35.234.13.73 待 scope。新 19 台是否承载 9299967204-xy8 vhost 被动源无法回答（FOFA/RapidDNS/urlscan 均无该线路索引），需 scope 批准后 SNI 探活（判据 kb 7209：403/11566B geo 页=vhost 在线）。
5. **附带情报**：c03-hh(194.29.187.20) 同机挂 hkg2-hkg.natvps.net（NAT VPS 提供商）——源站池可能是 NAT 端口转发落地面，值得查分配规律；nav-1..4 为机主导航/停放节点（nav-2=101.32.27.15 承载 3781c.com/166g.net 百度易搜跳转）；alpha-eks 为 CF 前置 EKS 面非源站。

自检：①结论已入 kb 7229（无 record_fact 工具可用）；②判据全部可复现（dig/FOFA 查询语句已附）；③非被墙——是被动源无法覆盖 vhost 级归属，通道本身没堵；④下一步维度：等 scope 批准做 19 新节点 SNI 探活，或查 natvps.net 端口分配规律。