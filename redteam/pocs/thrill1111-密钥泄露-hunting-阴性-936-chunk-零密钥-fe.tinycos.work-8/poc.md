# thrill1111 密钥泄露 hunting 阴性收口（i2812，2026-11-14）

## 可复用判据（换目标也适用）
1. **Cloudflare Pages `*.pages.dev` 有项目级通配 DNS**：任意 `<分支名>.<项目>.pages.dev` 都解析到同一对 anycast IP（本例 172.66.44.171/172.66.47.85）→ **DNS 层枚举分支完全无效，必须 HTTP 层区分**。
2. **状态判读**：`<项目>.pages.dev` 返回 404 + `<title>Deployment Not Found</title>` + "Nothing is here yet"（16141B 官方模板，server: cloudflare）= 项目命名空间存在（通配 DNS 未撤）但当前无任何生产/分支部署；若项目已删除则通配 DNS 撤销 → NXDOMAIN。本例 thrill.pages.dev + 16 分支别名 17/17 同型 404。
3. **fe.tinycos.work 区无泛解析**（canary 法验证：随机名 NXDOMAIN）→ DNS 枚举字典有效，解析成功即存在；但通配证书 *.fe.tinycos.work 使 CT 无法枚举项目名。两轮 83 候选（thrill/thrill-prod/thrill-staging/main/master/develop/preview/prod/production/test/qa/next/beta/release/v2/feature/dev + 单字母 a-h.fe + Netlify 式 branch--project/project--branch 组合）全 NXDOMAIN。
4. **前端密钥 hunting 路线对 thrill 已关死**：936 个本地 chunk（/tmp/thrill/js 171 + js2 68 + /tmp/js 405 + i2763/chunks 292）23 类密钥正则全阴性；烘焙常量仅生产值（dq=https://api.thrill.com、QK=PRODUCTION），无 staging 构建残留。Praxis 签名密钥/stytch_secret/stream secret 只可能走服务端路径（#2746 同结论）。
5. **平台代理不可达清单（本机）**：crt.sh(https+http)、grep.app、urlscan.io、searchcode.com、api.certspotter.com(本轮) → TLS unexpected eof；web.archive.org → 429/502 bot 封锁（CDX API 偶尔可用，勿重试循环触发封锁）；html.duckduckgo.com → 验证码。可用：FOFA MCP（domain/cert/body 轴）、dnsx、8.8.8.8 dig。

## 阴性明细
- FOFA：domain="fe.tinycos.work"=0、body="fe.tinycos.work"=0、cert="tinycos.work"仅 apex/www、domain="tinycos.work"=9 条（无任何 fe 主机被索引过）。
- Wayback CDX matchType=domain：thrill.pages.dev 仅 2 笔根页 200 快照（2024-02-27、2024-04-26），资产未存档——archive.org 恢复后可读 2024 老构建 HTML 的资产哈希名（老 chunk 若仍在某 CDN 命名空间下可能取到，未验证）。
- 副产品：a.test.tinycos.work / b.test.tinycos.work FOFA 实锤存活（172.66.41.40，Cloudflare WAF 页，零触达）——test 区单字母命名，归 2663 服务器权限线；thrill.com/thrill1111.com 的 staging/dev/uat/test 子域 DNS 全 NX，Sentry appName "staging - thrill.com" 的部署主机仍未定位。

## 证伪条件
若 thrill.pages.dev 或任一 *.fe.tinycos.work 主机恢复部署（CT 新签发 / 新解析记录 / FOFA 新索引），或 archive.org 恢复后 2024 快照资产露出与生产不同的烘焙常量，本阴性作废需重打。