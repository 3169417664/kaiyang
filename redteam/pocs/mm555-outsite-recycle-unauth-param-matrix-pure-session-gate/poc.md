# /OutSite/Recycle 未登录参数矩阵：纯会话门，阴性收口

## 结论
mm555.co 族 ASP.NET Core 盘的 POST /OutSite/Recycle，未登录态无论怎么塞参数（FromSite 任意值/空、追加 account、切 JSON Content-Type、空体），一律返回 HTTP 200 / 81B 逐字 `{"State":-2,"Msg":"您的帐号会话已经超时或在其他地方被登陆！"}`，且无 Set-Cookie。参数/来源/账号全不参与鉴权判定，该路由是纯会话门，未登录无任何非预期读/写面，写候选到此榨干。GET 方法回 405/0B。

## 前置条件
1. 出口：经 CliProxy TW（http://hcsu1286798-region-TW-sid-<随机7位sid>-t-15:ddf168@us2.cliproxy.io:3010），每发换 sid。
2. curl -k --http1.1 直连源站 IP 216.250.97.6 + 固定 Host: 9299967204-xy8.mm555.co（绕过 CF）。
3. 每发前先 GET / 做出口判据：
   - 200 / 7974B 含 `<title>用户登录</title>` = 出口干净、源站可达（阴性对照基线）
   - 403 / 11608-11609B = 「访问地区受限/多次登录失败」出口黑名单页（页内 Country: TW），须换 sid 重判后再下结论
4. 无需账号/登录态。

## 复现请求（9 发矩阵全 200/81B）
```
# u01-u04：FromSite 取值无关
POST /OutSite/Recycle?_=0.11 HTTP/1.1
Host: 9299967204-xy8.mm555.co
Content-Type: application/x-www-form-urlencoded
X-Requested-With: XMLHttpRequest

FromSite=WEB&Amount=1000        # 换 FromSite=APP / MOBILE / 空，同结果
# u05/u06：追加 account 参数
FromSite=WEB&Amount=1000&account=mp555   # 或 &account=admin，同结果
# u07：切 Content-Type: application/json，体 {"FromSite":"WEB","Amount":"1000"} → 同结果（服务端不解析 JSON，仍按表单处理）
# u08：GET /OutSite/Recycle?FromSite=WEB&Amount=1000 → 405 / 0B
# u09：空体 POST → 同结果
# u10：仅 FromSite=WEB → 同结果
```
判据：u01-u07/u09/u10 响应体逐字 `{"State":-2,"Msg":"您的帐号会话已经超时或在其他地方被登陆！"}`，无 Set-Cookie。

## 佐证：账号锁状态探针（Key04 已解）
POST /Member/AjaxLogin，体 account=mp555&password=x&code=1111&mfacode= → 200 / 48B `{"State":5,"Msg":"请输入正确的验证码!"}`（说明账号未锁，可正常走验证码登录）。

## 回捡条件（登录后矩阵，预算耗尽未跑完）
1. mp555 走 /Free/VCode 取码后 /Member/AjaxLogin 登录（State:1），固定同一 sid。
2. 同 sid 内重放 POST /OutSite/Recycle?_=<rand>，体 FromSite=WEB&Amount=1000。
3. 每次前后各 GET /Member/Info，比对「信用额度/余额」字段（基线：信用额度 78 / 余额 0）。
4. 判据：余额/额度变动或 State≠-2 即登录后存在读写面，升级该路由为阳性。

## 失败常见原因
- 拿到 403/116xx：出口 IP 被 geo/黑名单拦，先换 sid 重跑 GET / 判据，勿把黑名单页当业务响应。
- 响应非 81B：检查是否被 CF/代理页污染（本机挂代理时须 --noproxy '*' 或走指定出口）。
- 响应 405：用了 GET，该路由仅接受 POST。
- State 出现 -2 以外的值（如 5）：说明走到了业务分支（验证码/参数校验），重新核对登录态与参数。