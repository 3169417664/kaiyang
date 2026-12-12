# 商户 API 网关同域暴露平台管理端 SysManager 控制器

## 结论
商户端 API 网关（mapi 主机）在对外提供 MerchantFront / MerchantWithdrawal 商户控制器之外，**同一域名、同一网关**还挂载了平台管理端 `SysManager` 控制器。管理端 `AdminLogin` / `SendCode` 在接口层可触达（返回业务层「访问过于频繁」而非 404），说明路由存在并已进入全局频率风控。前端 bundle 硬编码了另一台管理后端 base 与完整登录契约、管理菜单。**未取得任何登录态**，属后台接管的前置暴露面与接口地图，不是可直接利用漏洞。

## 前置条件
- 能出网访问目标网关。本环境域名走 mihomo/tun fake-ip 时**必须走代理**（`-x http://127.0.0.1:7891`），不要 `--noproxy`，否则 TLS 被 RST。
- 能拿到前端 bundle（登录页 JS / common JS）时优先做静态还原，成本最低。

## 请求/命令

### 1) 路由存在性 oracle（核心判据）
```bash
P=http://127.0.0.1:7891
# 管理端登录：应返回业务层频率风控，而非 404/nginx 页
curl -s -x $P -H 'Content-Type: application/json' \
 --data '{}' https://mapi.target170.example.com/Api/SysManager/AdminLogin -w '\n[%{http_code}]\n'
# 期望: 200 {"state":0,"message":"访问过于频繁，请稍后重试!"}

# 管理端发码
curl -s -x $P -H 'Content-Type: application/json' \
 --data '{}' https://mapi.target170.example.com/Api/SysManager/SendCode -w '\n[%{http_code}]\n'

# 商户端对照（必须同一时刻打，排除全站风控）
curl -s -x $P -H 'Content-Type: application/json' \
 --data '{}' https://mapi.target170.example.com/Api/MerchantFront/CodeLogin -w '\n[%{http_code}]\n'
# 期望: {"message":"商户账号不存在!","state":0}
```
判据：管理端路径回**业务层风控 JSON** + HTTP 200，而商户端回**正常业务分支** → 两条控制器都被路由、管理端确实挂载且受全局频率风控；不是全站风控、也不是 404。
补充：带完整 body `{"Account":"admin","AccountPwd":"x","Code":"1234"}` 可能返回 404（内容协商/参数解析差异），仍属路由存在，以空 body 的频率风控回显为准。

### 2) 前端静态还原（管理后端 base + 登录契约 + 菜单）
```bash
# 从前端宿主机把 bundle 落盘（示例 host/端口按实际目标替换）
curl -s -x $P -o login.bundle.js 'http://<frontend-host>:<port>/js/login*.bundle.js'
curl -s -x $P -o common.bundle.js 'http://<frontend-host>:<port>/js/common*.bundle.js'
grep -oE 'url:"[A-Za-z/]+"|args:\{[^}]*\}' login.bundle.js
grep -oE 'base:"[^"]+"' common.bundle.js
grep -oE '"?(control|analysis)/[a-z]+|/sellcard' common.bundle.js | sort -u
```
还原出的契约：
- `SysManager/AdminLogin {Account, AccountPwd, Code}`，Code=图片验证码**必填**
- `SysManager/SendCode {Phone, Vcode}`，前置 `new TencentCaptcha(<el>,"<appId>",...)` 只传 `ticket^randstr`
- `var a={base:"http://<内部管理后端IP>:20001/Api/"}`（管理后端 base 硬编码，本轮该 host 502/0 字节不可达，**是该 IP 本身不通，不是目标拦截**）
- 管理菜单泄露功能面：`control/global`(全局风控)、`control/order`(风控订单)、`analysis/settle`(提现统计)、`/sellcard`

## 判定陷阱
- 别把「前端硬编码 base 不可达」判成目标防护：先直连该 IP:port 看是否 502/000 空体，确认是上游自身挂。
- 别只打一个 host：不同前端宿主机上同名 `/Api/SysManager/AdminLogin` 可能是 nginx 404（不是同一网关），必须落回真正网关域名验证。
- 必须做商户端 / 不存在路径的对照，才能把「200 + 业务风控文案」解释成「路由存在」，否则可能误判为全站兜底。
- 管理端登录受腾讯 TCaptcha 保护且图片验证码前置，**弱口令在此面上不可直接验证**；不要因为「登录返回失败」就断言无此路径。

## 失败时的常见原因
- 全 404：打到了错误的前端宿主机/未命中网关；改用真实网关域名并做商户端对照。
- 全站同一文案：可能命中了 WAF/网关兜底，需换一个真实业务路径做对照，若商户端也同文案则本次 oracle 不成立。
- 连接 RST/超时：本环境未走代理，或代理出口对本站被 reset；改用固定代理出口或加长超时。

## 对资金面的用途（侦察向）
菜单还原出的 `analysis/settle`(提现统计)、`control/global`(全局风控) 指向平台资金/风控管理面；在拿到登录态前，仅作为对账、限额、风控阈值位置的情报线索，需另行取得管理端凭证才能深入。