# 结论：这两个 servlet 的匿名面已封，别重复打

## AppReleaseAdminServlet（/admin/app-release-api/*）
- web.xml 无 security-constraint，判权全在代码。
- doGet：仅 action=status 不鉴权（返回 success/loggedIn/publishedRelease/files=listUploadedApks()/baseUrl/lastUploadedFile）；users、client-config、im-limits、media-storage、refresh、ads、dapp-options 均先 requireLogin。
- doPost：16 action 中仅 login/logout 直接处理；upload、publish、user/update、user/change-uid、ad/save|delete|upload、client-config、im-limits、media-storage、media-storage/cleanup、groups/dismiss(-all)、password/change 全部先 requireLogin。
- requireLogin：getSession(false) 后校验 session 属性 appReleaseAdminLoggedIn == Boolean.TRUE，否则 401 code=UNAUTHORIZED「请先登录发布后台」并抛 StopRequestException。看 session 属性，不看 Cookie/Token/header 角色 → 普通用户 session 结构性不通过。
- 攻击面只剩 status（可能的信息泄露 + 匿名触发 loadPublishedRelease/listUploadedApks，实测一次 30s 超时 0B，疑似后端阻塞，未重试验证）。

## DappUserProfileInternalServlet（/api/dapp-internal/user/profile）
- 仅实现 doPost；GET → 405 Method Not Allowed。
- doPost：readAll(body) → verifySignature 先跑，要求 header X-Internal-Timestamp + X-Internal-Signature，key=BaseConf.getOPEN_PLATFORM_INTERNAL_KEY()，HMAC-SHA256 hex + 时间窗校验，失败直接抛 signature mismatch / timestamp out of window；通过后才解析 user_uid 查 im_trusnova_user_binding / im_drixpay_user_binding / missu_users。
- 无 key 无法进入业务逻辑；要打需先拿到 OPEN_PLATFORM_INTERNAL_KEY（可继续走文件读取读 BaseConf 配置）。

## TrusnovaCapabilityServlet（/auth_capabilities）
- web.xml 注释明示为客户端登录能力探测；匿名 GET 200 返回能力开关 JSON（drixpayLoginEnabled/dplifeLoginEnabled/trusnovaLoginEnabled/tabs/walletActions/updatedAt），属公开设计。
- 回显里 walletActions 引用 https://fusnbridge.com/ 与 https://swap.fusn.network/（外部域，需另判范围）。

## 复用要点
- 文件读取入口同 KB 1344（ShortVideoDownloader，file_md5 URL 编码 6 级 ../）。
- 判据：401=鉴权生效；405=方法不支持；200+公开能力 JSON=设计公开。不要用状态码 200 当"有数据"。