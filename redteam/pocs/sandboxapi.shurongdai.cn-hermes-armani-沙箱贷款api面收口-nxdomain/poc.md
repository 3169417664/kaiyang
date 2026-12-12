# sandboxapi.shurongdai.cn 沙箱 API 面阴性收口（i2338）

## 结论
wallet 2.0.0 bundle（src_p_index/contact/realname/service）里的沙箱分支主机 sandboxapi.shurongdai.cn（hermes/armani）为死路：
1. 公开 DNS NXDOMAIN，A/AAAA 均无记录；
2. 源站 103.41.0.227 Host 头直连时所有路径落入默认「系统升级中」SPA 兜底（Server: BrWeb，4208B），无 nginx server block 路由到任何后端——与 loan.shurongdai.cn 空壳前端同款行为；
3. 源站 120.133.61.170 返回 403（域名级 WAF/白名单）。

即：不存在放宽鉴权（免 checkToken/调试接口可达）的沙箱贷款后端，hermes/armani 的 实名/身份证OCR/放款明细 在沙箱面无承载。

## bundle 还原的精确映射（修正意图里的近似）
- URLAPI（armani，生产 api.shurongdai.cn/armani/）承载 PII 面：applyinfo/loadRealName.do(读实名=姓名/身份证)、borrow/listBorrow.do(放款明细)、bankcard/list.do(银行卡)、applyinfo/loadBasicInfo.do(地址) 等 ~50 个 .do；
- URLMOON（moon，生产 moon.shurongdai.cn/moon/）承载：applyInfo/realName.do(提交实名)、applyInfo/getIdOcrInfo.do(身份证OCR)；
- URL（hermes，生产 openapi.shurongdai.cn/hermes/）只承载非 PII 接口：applyinfo/saveIdTwo.do、my/checkRegion.do、my/isCanLoan.do、productv3/getActivityConfigProduct.do、productv3/getRecommendWhiteList.do、v3/index/listTopicProduct.do、my/repayOpResult.do、browseRecord/createProductBrowseRecord.do。
- 沙箱分支：hermes→sandboxapi.shurongdai.cn/hermes/、armani→sandboxapi.shurongdai.cn/armani/、moon 不变(moon.shurongdai.cn/moon/)；触发条件=window.location.href 命中 //sandbox.shurongdai.cn。

## 生产等价面状态（阳性对照）
- armani=api.shurongdai.cn/armani/ → 403 {"code":10201,登录状态异常}（会话过滤，无 fail-open，印证 kb 652/#2118/#2329）；
- prada.shurongdai.cn/prada/borrow/listBorrow.do → 200 {"code":10201}；
- hermes=openapi.shurongdai.cn/hermes/applyInfo/realName.do → 502 Bad Gateway（上游死）；
- moon=moon.shurongdai.cn/moon/applyInfo/getIdOcrInfo.do → 502。

## 跨线线索（交规划者）
sandbox.shurongdai.cn（沙箱前端）在源站 103.41.0.227 返回 403 Forbidden（nginx BrWeb）——与 sandboxapi 的「落入 SPA 兜底」不同，说明该 Host 存在 nginx server block 或 WAF 规则、且被主动拒绝（可能 IP 白名单/仅内网）。若后续有内网/VPN 立足，sandbox.shurongdai.cn 前端（其会调用 sandboxapi 沙箱 API）可能是残留的沙箱环境入口；公网/源站侧已确认不可达。