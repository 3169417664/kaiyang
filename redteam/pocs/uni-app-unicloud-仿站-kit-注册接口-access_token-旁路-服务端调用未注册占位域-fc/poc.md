## 检测步骤（均为一句话 curl，非破坏性）
1) 从客户端 bundle（uni-app 的 app-service.js）grep：
   - `registerForm.access_token` 与 `delete this.registerForm.code`（短信码旁路逻辑）
   - `MOBILE_REQUEST_URL:function(){return""}`、`appId:"__UNI__xxxxdddD"`、`AUTH_REQUEST_URL` 占位域（开发者未配置 univerify）
2) 对目标 POST /index.php/api/user/register，密码需过两关：先满足“至少8位+大写字母+仅字母数字”，再过弱凭据验证黑名单（如 Qw7Zn3Kp9R）：
   - 基线（无 access_token、code=000000）→ {"code":0,"msg":"请输入正确的短信验证码"}
   - 带 `access_token=RANDOM&openid=RANDOM` → 200 {"code":0,"msg":"cURL error N: Could not resolve host: <后端配置的 getMobile 主机> ..."}
   - 带 access_token 但不带 openid → {"code":0,"msg":"Undefined array key \"openid\""}
3) 对回显出的 getMobile 主机做 DNS/WHOIS 判定是否可注册：
   `dig +short NS <host> @1.1.1.1` 与 `whois -h whois.verisign-grs.com "domain <apex>"`；空/NXDOMAIN + No match = 悬挂依赖可被抢注。
4) 参数覆盖测试（url/request_url/mobile_request_url/host/getMobile_url/appid/phoneNumber）确认 URL 固定、不能本地直接通过校验。

## 判据与影响
- 出站 cURL 错误存在 = 服务端确实按客户端可控的 access_token 分支发起固定上游请求（未鉴权触发）。
- 占位域未注册 = 供应链/悬挂依赖风险；抢注后可控 getMobile 返回 → 短信验证码旁路、注册建号（进而可推余额回读/提现类目标）。
- 同时属于信息泄露：未鉴权方可见内部配置主机名、PHP 警告、HTTP 客户端错误细节。

## 负面/边界
- access_token 值本身不能改变目标 URL；不能直接本地伪造 phoneNumber 字段绕过。
- 若后端配置的是真实 bspapp.com 子域且服务正常，则本风险不成立（需以实测回显的主机为准）。
- 未带 access_token 也完全不带 code 时是 500 ThinkPHP V8.1.1 通用错误页（非业务报错），不要误判为绕过成功。

## 证据与镜像（2026-11-10，task#8 / finding#215）
- 源站直连（绕 CF 530）：47.239.4.190 与镜像 47.238.203.16，同一请求返回完全相同的 cURL error 6。
- 回显主机：https://fc-mp-xxxxxx.next.bspappxxxxx.com/getMobile（xxxxxx 为开发占位，真实 uniCloud 域为 bspapp.com，属阿里云，NS VIP3/VIP4.ALIDNS.COM）。
- 可注册性：dig NS/A/SOA 三源全空（NXDOMAIN）；Verisign whois → No match for domain "BSPAPPXXXXX.COM"。
- 原始回显留存：/opt/artex/data/tasks/8/i8773/probe*.txt、probe_out.txt。
- 抢注后伪 phoneNumber 建号属代码路径推断，本轮未实际执行（不要把推断写成已验证）。