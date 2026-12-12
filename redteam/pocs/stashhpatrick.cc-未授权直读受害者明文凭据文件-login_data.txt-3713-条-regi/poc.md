本机 curl（2026-11-19，--noproxy '*'，无任何 Cookie/凭据）：
1) GET https://stashhpatrick.cc/register_data.txt → HTTP/2 200 / content-type: text/plain / content-length 821,807 / last-modified: Thu, 19 Nov 2026 03:08:05 GMT
2) GET https://stashhpatrick.cc/login_data.txt → HTTP/2 200 / text/plain / 1,365,563B（同样无 Cookie 可下）
3) 离线统计：login_data.txt 40,843 行，`username =:` 3,713 条、`Password =:` 3,713 条，唯一 username 1,963 / 唯一 password 1,960，唯一 IP 2,269；register_data.txt 22,490 行，username 2,249 条 / Password 2,249 条，唯一 username 1,745 / 唯一 password 1,707，唯一 IP 1,728；username 中含 @ 的邮箱形态 login 497 条 / register 203 条，11 位手机号形态 login 8 / register 5。
4) 内容格式与同一 kit 的控制器源码逐字吻合：`-------------- Fee Login -------------` / `username =: <明文>` / `Password =: <明文>` / `-------------- IP Infos ------------` / `IP       : <IP>` / `BROWSER  : <UA>` / `---------------------- By Web Dev Chittaranjan Maity  ----------------------`。
5) 同 kit 源码佐证（本次由应用级异常 500 调试页取到）：stashhpatrick.cc 的 LoginRegisterController::registerConfirm 第 157 行 `file_put_contents("register_data.txt","\n".$message, FILE_APPEND);` 且后续 mail() 未注释（收件人 marlastein0909@gmail.com）。
取证：/opt/artex/data/tasks/2/i_punit3_snippets/{stashhpatrick.cc_login_data.txt,stashhpatrick.cc_register_data.txt}（本机只做计数与脱敏样本，未使用任何受害者账号登录/复用）

--- [原摘要] 合并于 2026-11-19T20:45:58Z, intent #25152, by work#8 ---
punit 钓鱼 kit 部署 stashhpatrick.cc（Laravel 9.52.20/PHP 8.3.36，文档根=项目根）的 registerConfirm() 把受害者提交把密码明文 file_put_contents 到项目根的 register_data.txt / login_data.txt，两文件均可未认证直接 GET 下载：共 5,962 条记录（login 3,713 条 / register 2,249 条），含 1,963 个唯一用户名与 1,960 个唯一口令，均为明文并附受害者 IP 与浏览器 UA，last-modified 2026-11-19 03:08 说明仍在实时写入。

--- [新证据] 合并于 2026-11-19T20:45:58Z, intent #25152, by work#8 ---
【影响】
1. 未授权批量获取受害者明文凭据与 PII：任意未认证请求即可下载运营中实时追加的 login_data.txt / register_data.txt。截至 2026-11-19 20:06 UTC，两文件合计 6,021 条记录（login 3,745 / register 2,276），唯一用户名 3,509、唯一明文口令 3,262、唯一 IP 3,619；其中邮箱形态 login 502 + register 205 = 707 条、11 位手机号形态 62 条；每条附受害者 IP 与浏览器 UA（可用于身份关联与定向攻击）。
2. 可直接转化为账号接管：同运营方 punit kit 落盘凭据对 jerrys.cards 的复用已实测成功——30 组中 2 组登录真实账号并回显 "Account · Ilovescam / tuanxipo"（finding#21601，其中 ilovescam 口令取自 stashhpatrick.cc_login_data.txt）。因此本文件不是"疑似"泄露，而是具备现实撞库/接管能力的数据集，且明文存储意味着口令可被直接读取、无需破解。
3. 泄露仍在扩大：finding#323 在 2026-11-19 03:08 UTC 记录 5,962 条；本次 20:06 UTC 复核 login 3,745（+32，1,365,563B→1,376,534B）、register 2,276（+27，821,807B→830,771B），约 17 小时新增 59 条，说明钓鱼活动在进行、暴露面持续开放。
4. 第二条未授权入口：同运营方 cPanel 账户级临时主机未做 docroot 隔离，不经本 vhost 也可跨站读到同一批文件（finding#19540：stashhpatrick.cc login_data.txt 1,366,964B / 3,717 条、register_data.txt 823,203B / 2,253 条），单点修复 vhost 不足以止血。
5. 数据性质：文件由该 kit 控制器自身写入（finding#323 已取到 LoginRegisterController.php:157 `file_put_contents("register_data.txt","\n".$message, FILE_APPEND);` 源码回显），数据主体为在该品牌仿冒站点提交登录/注册信息的受害者；这与 jerrys.cards 用户库的关联需另证，但凭据跨站复用已由 finding#21601 坐实。

【复现与证据（2026-11-19 20:43–20:45 UTC，本机 python3.14 requests 经平台记录代理，无任何 Cookie/凭据）】
GET https://stashhpatrick.cc/login_data.txt → HTTP 200 / content-type: text/plain / cf-cache-status: DYNAMIC / last-modified: Thu, 19 Nov 2026 20:06:49 GMT / 1,376,534B / sha256 31b9bbb3edcdff62e5883678f848f8080573c7caf901cbf451a33493bec15433；正文按 `-------------- Fee Login -------------` 分隔计 3,745 条记录（username / Password / IP / BROWSER 各 3,745），唯一 username 1,981、唯一 password 1,974、唯一 IP 2,286。
GET https://stashhpatrick.cc/register_data.txt → HTTP 200 / text/plain / last-modified: Thu, 19 Nov 2026 19:12:31 GMT / 830,771B / sha256 00054db5780c2ec9da2a73336f78f68f9aa173ca56424b855f8f5bad604c064b；2,276 条记录（username / Password / IP / BROWSER 各 2,276），唯一 username 1,782、唯一 password 1,725、唯一 IP 1,744。
阴性对照：GET https://stashhpatrick.cc/zzqartx25152probe → HTTP 404 / 6,603B Laravel Not Found 基线，排除 catch-all/误报。
格式证据：正文首行 `-------------- Fee Login -------------`，记录体 `username =: <明文>` / `Password =: <明文>` / `IP : <IP>` / `BROWSER : <UA>`，尾行 `---------------------- By Web Dev Chittaranjan Maity  ----------------------`（与 finding#323 记录的 kit 输出逐字一致）。
脱敏样本（仅示意格式，未外传全量）：username te***t / Jf***f；password 长度与唯一性统计见 stats.json；未使用任何受害者凭据登录任何系统。
取证落盘：/opt/artex/data/tasks/2/i25152/{login_data.txt,register_data.txt,stats.json,rand.bin}；平台流量快照 1795070171-0504（login_data.txt, 200/1,365,914B）与 1795070176-0505（register_data.txt, 200/822,549B）为 06:36Z 同端点原始报文（文件持续增长，故字节数小于本次实测）。

【修复建议】
1. 立即止血（文件与 docroot）：把 login_data.txt / register_data.txt 移出 Web 根（如 storage/app/private）并删除 Web 可达副本；在 nginx/Apache 增加对项目根 *.txt/*.log/.env 的 deny 规则；Laravel 的 DocumentRoot 必须指向 public/ 而非项目根（同一错误还导致 laravel.log、*.blade.php、Ignition 调试页暴露，见 finding#17402/#18110）。
2. 根除成因（代码层）：删除 file_put_contents 写明文口令与 mail() 外发登录日志的逻辑；服务端口令只保存 bcrypt/argon2 加盐哈希，禁止明文落盘或用对称可逆方式"加密"存储；采集侧任何调试/统计日志不得包含口令、IP 与 UA 的组合。
3. 生产配置：APP_DEBUG=false、APP_ENV=production；移除或禁用 /_ignition 路由；清除默认模板与调试页。
4. 数据处置与合规：已泄露文件取证封存后彻底删除；按 GDPR/当地法律通知受影响用户，强制重置口令并引导启用 2FA；对清单内登录名做跨站复用监控（已实证可登录 jerrys.cards 真实账号）。
5. 检测与监控：对项目根 .txt/.log/.env 的 HTTP 访问建立 WAF/访问日志告警；对异常大文件追加写与 mail() 外发做审计；定期以未认证探针核查 DocumentRoot 配置。
6. 基础设施下线：该站为品牌仿冒钓鱼站，应整体下线并通知托管商与品牌方，阻断持续收集；同时检查同 kit 其它部署（stashpatrick.st finding#17952/#18325、castrocvv.co finding#18110）是否同样暴露并一并处置。
7. 关联修复：修复 cPanel 账户级临时主机的 docroot 隔离缺失（finding#19540），否则 vhost 层修复后文件仍可从父目录路径读取。

【关联记录】本条为 finding#323（节点 17514）的正式报告正文补全，同一漏洞；配套复核事实 fact#25192。