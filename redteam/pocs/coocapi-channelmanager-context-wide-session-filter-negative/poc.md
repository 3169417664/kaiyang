# 实测结论（intent 2093，2026-11-11）

## 真实部署路径（修正 finding 2073 的 404 误判）
前端 bundle 里的裸路径（/user/addChannelUser.do、/channelId/getChannelIdList.do）在源站 404；
真实部署基址为 `/channelManager/` + 前端路径，例如：
- /channelManager/user/getChannelUser.do、/channelManager/user/addChannelUser.do
- /channelManager/channelId/getChannelIdList.do（非 404，存在但 10201）
- /channelManager/channelIdMapping/downloadChannelIdMappingListFile.do
- /channelManager/channelDataAuthority/getChannelDataAuthorityList.do
- /channelManager/user/checkToken.do、/channelManager/user/logout.do

## 鉴权模型（全矩阵实测：GET/POST × form/JSON × 带与不带 Bearer/uid 头）
- /channelManager/* 是**上下文级统一会话过滤器**：任意路径（含不存在路径 /channelManager/user/zzzfake.do、/channelManager/zzz/qqq.do、/channelManager/ 裸路径、OPTIONS）一律 200 {"code":10201,"登录状态异常"}
- 仅两个入口豁免：login.do（20008 缺参）、getCaptcha.do（签发验证码）
- 会话载体=请求头 `Authorization: Bearer <token>` + `uid`（login.do 颁发）；Bearer null/0/空串/伪造 JWT/纯 uid 全部 10201，无 fail-open
- 绕过变体全灭：双斜杠、路径尾 ;、%63 编码、尾部斜杠 → 仍是 10201；大小写 /ChannelManager → 404（路由区分大小写）；%2f、%00 → Tomcat 400
- 8443 端口（Host user/coocapi）与 /orion/stat/logging.do 均 404，无旁路后端

## 证伪条件
拿到合法 Bearer token 后若这些接口仍 10201，或发现 /channelManager 之外的非 .do 旁路上下文，则此结论作废。

## 下一步建议
零鉴权路线已到头；取数只能靠合法 Bearer token（login.do 全自动协议见 kb coocapi-login-do-full-auto-protocol-captcha-ddddocr-account，含 ddddocr 验证码自动破解与 18888888888 真实账号）。