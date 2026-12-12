# 阴性：.html 后缀 + 宽松末段变量在 admin 写路由上不落库（api.web3fund.top）

## 实测矩阵（无 Cookie/Token，单发不重试，2026-11-11 task#198 intent#39629）

| 请求 | 结果 |
|---|---|
| PUT /api/admin/{announcements,banners,systemconfigs}/1（无 .html 基线） | 401 0B |
| PUT /api/admin/announcements/1.html 空body / {} / bundle 真实字段合法体 | 400 121B BasicError（path 原样回显） |
| DELETE /api/admin/announcements/1.html | 400 121B |
| PUT /api/admin/banners/1.html 空body / {} | 400 115B |
| DELETE /api/admin/banners/1.html | 400 115B |
| PUT /api/admin/systemconfigs/1.html 空body | 400 121B |
| PUT /api/admin/systemconfigs/1.html {} | 404 0B（controller 自返，非 BasicError） |
| DELETE /api/admin/systemconfigs/1.html | 500 131B BasicError |
| PUT /api/admin/systemconfigs/CURRENT_NETWORK.html（公开存在的 key，幂等体 {key,value,type}） | 404 0B |
| PUT /api/admin/systemconfigs/ZZZZ_NOT_EXIST.html（不存在 key） | 404 0B（与上行字节级一致） |
| DELETE /api/admin/systemconfigs/ZZZZ_NOT_EXIST.html | 500 144B（与存在 key 的 DELETE 一致） |
| PUT /api/admin/systemconfigs/CURRENT_NETWORK%2Ehtml | 401 0B |
| PUT /api/admin/systemconfigs/CURRENT_NETWORK.html/ | 404 0B |
| 回读 GET /api/config/system | CURRENT_NETWORK 仍 bsc-mainnet，24 键无改动 |

## 判读

- 三族写路由的 .html 形态都能穿过 Security（401→400/404/500），但：
  - announcements/banners 的 `@PathVariable` 是 Long，"1.html" 类型转换在方法调用前失败 → 400；换合法体仍 400 证明与 body 无关。
  - systemconfigs 的 `@PathVariable` 是 String（配置 key），"CURRENT_NETWORK.html" 原样作为查询键 → 404；**存在 key 与不存在 key 的响应完全相同**，直接证伪「服务端 strip 后缀后进入更新逻辑」。systemconfigs 记录字段为 `{key,value,type}`（bundle SystemConfigs chunk），路径变量不是数字主键。
  - DELETE systemconfigs 对任何 key 都 500（进方法体后异常），同样不落库。
- 后缀匹配未生效：`%2E` 编码点被 Security 按原始 URI 判为非 .html → 401；尾斜杠无效。
- 唯一成立的是「鉴权层被 *.html 白名单放行」这一既有事实（见弹药 api-web3fund-top-spring-security-html-suffix-admin-bypass）。

## 不要做什么

- 不要再对这三族发 PUT/DELETE 的 .html 变体（含 id=1、真实 key、合法体、%2E、尾斜杠）。
- 想改 systemconfigs 只有拿到 admin JWT 後走正常鉴权，或找到 Security 白名单内另一条无需污染变量即可命中的写路由（后者本轮未发现）。
- 副产品：GET /api/config/system 零鉴权返回全部 24 个配置键（含 dynamic_tax_penalty_receiver、rpc_urls_bsc-mainnet 内嵌 NodeReal API key），属独立的配置面未鉴权读线索，非本写面结论。