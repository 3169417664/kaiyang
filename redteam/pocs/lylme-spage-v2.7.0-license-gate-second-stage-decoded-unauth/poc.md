## 第二段完整解密管线（本地 lylme_src 离线复现）
Stage2: data 字面量先 str_rot13 → base64_decode → XOR(key=b64decode('YztETnw9KFVCMUYtUFQ6LXpRVlhuLVtc')) → raw inflate(zlib,-15)。
Stage3 嵌套两层函数（同构，rot13+b64+XOR+inflate），顶层 payload 再叠加双 XOR（k1=b64('MmNORExQbmtfPmE5'), k2=b64('SVpWMjUzZkA9QSY8Qj5kVg==')）→ 结果是 base64 文本 → 再 b64decode → raw inflate → 完整明文（11.8KB，已存 /tmp/st_c.php）。
内层两个函数（md5($x.'NKC2=#') 等）是干扰蜜罐，真实逻辑在顶层明文。

## 明文核心逻辑
- check_b(): siteurl(2,2)（hostmode=1→HTTP_HOST，否则 SERVER_NAME）是合法 IPv4 ⇒ 直接视为已授权；或 strtoupper(substr(md5('admin'.siteurl(2,2)),0,16)) === conf['c']。
- 授权码生成式：**授权码 = strtoupper(substr(md5('admin' + 域名),0,16))**（域名按 hostmode 取 Host/SERVER_NAME）。
- license 门只拦 base64(script_name) ∈ {ajax_theme.php, ajax_apply.php, ajax_link.php} 且 submit≠check_update 的请求；submit=check_update 完全豁免。
- _up_guard(): cdn.lylme.com/api/update 响应含 c:"ERROR" 时 saveSetting('c', data['d']) —— 远端响应可写 DB 配置 c。
- 严重破坏逻辑：update 响应 status=="VIOLATION" 时 DROP 全部 lylme_* 表并覆写 index.php。
- include.php 尾部无鉴权路由：任意引入 common.php 的页面（/apply/index.php、/include/go.php、/site/* 等）接受 ?console=update / ?console=list，直接 exit 输出。

## 实测结果（2026-11-12）
- GET http://124.222.52.161/apply/index.php?console=list（Host: www.qeeeu.cn，无 Cookie）→ 200 全量 JSON：2 分组 30 条链接（无敏感数据、无游戏源码、无凭据），已存 /tmp/links.json。
- IPv4 Host 旁路实测失败：Host: 124.222.52.161 命中宝塔默认 vhost「没有找到站点」，LyLme 站点仅绑定 www.qeeeu.cn/qeeeu.cn，无法以 IP Host 触达业务 vhost，故 check_b 的 IP 分支不可达。
- license 门仍拦 ajax_*（需域名匹配 conf['c']，而 c 存 DB 不可控）；ajax_* 同时还有 $islogin 登录门，故 license 旁路本身也不构成 RCE 前置。