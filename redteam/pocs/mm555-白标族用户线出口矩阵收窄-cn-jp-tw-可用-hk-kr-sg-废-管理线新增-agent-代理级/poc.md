# mm555 白标族出口矩阵收窄 + /Agent 鉴权面 + 两线登录协议不同构

## 用途
打 mm555.co 白标族（或任何同构 ASP.NET Core MVC 盘）时：① 选定代理出口（勿浪费 HK/KR/SG 出口）；② 管理后台入口评测把 /Agent/Index 与 /System/Index 并列；③ 会员线登录脚本必须与 admin 线分开写（协议不同构）。

## 前置条件
1. CliProxy 网关格式：`http://hcsu1286798-region-<REGION>-sid-<NEW_SID>-t-15:ddf168@us2.cliproxy.io:3010`，每发独立新 sid。
2. 本机裸出口对用户线过不了 CF challenge（61.228.33.165 TW 中华电信实测 403/5396B `<title>Just a moment...</title>`，连发 5 次全同）→ 用户线必须走代理。
3. curl -k，管理线源站直连用 `-H 'Host: <vhost>'` 或 `--resolve`。

## ① 用户线出口矩阵（每区独立新 sid，各 1 发，零凭据）

```
GET https://9299967204-xy8.mm555.co/Member/Login
```

| 出口 | 结果 | 判读 |
|---|---|---|
| 本机裸（TW 中华电信） | 403 / 5396B / Just a moment | CF challenge，裸出口废 |
| CliProxy region-HK | 403 / 10993B | 源站 geo 页，HK 废 |
| CliProxy region-CN | 200 / 7024B「用户登录」 | ✅ 可用 |
| CliProxy region-JP | 200 / 7024B | ✅ 可用 |
| CliProxy region-KR | 403 / 5396B | CF 页，KR 废 |
| CliProxy region-SG | 403 / 10948B | geo 页，SG 废 |
| CliProxy region-TW | 200 / 7024B | ✅ 可用 |

**判据：用户线只剩 CN/JP/TW 三区可用。HK/KR/SG 三区已废，别再拿这三区出口打用户线，避免把「出口脏」误判成「目标变了」。**

管理线源站对照（`https://216.250.97.6/Member/Login` + `Host: 30107071-xy8.mm555.co`）同法 5 发（x643879/x413311/x361624/x244609/x658657）：4×200/7747B + 1×000（出口抖动），稳定可达，无 HK/KR/SG 那种分区废问题。

## ② 管理线新增鉴权面 /Agent（代理级控制器）

Host `17766256-ruj.mm555.co` @ `103.73.67.194`（经 TW sid，每路径独立 sid）：

```
GET https://103.73.67.194/Agent/Index
→ 302 / 0B / Location: /Member/Login?ReturnUrl=/Agent/Index / Server: nginx/1.24.0
（与 /System/Index 的 302 形态、Location 写法、Server 头逐字段一致 → 同一鉴权中间件分支）

GET https://103.73.67.194/Agent/GetWaring
→ 200 / 81B / {"State":-2,"Msg":"您的帐号会话已经超时或在其他地方被登陆！"}
GET /Notices/Msg → 同款 200/81B
GET /Member/Online → 同款 200/81B

GET /Home/ServerTime → 302 →ReturnUrl=/Home/ServerTime
GET /System/Index → 302 →ReturnUrl=/System/Index
GET /System/SysConfig → 403/11608（该发撞黑名单页）

GET /Agent/Login /Agent/AjaxLogin /System/Login /System/User /Manager/Index → 全 404 / 0B
```

管理端静态 JS（`ad.js`，60596B）内确认存在 `/Agent/GetWaring`、`/Cash/Message`、`/Cash/UnCheckedTransfer` 调用面。

**判据：存在代理级（Agent）控制器，与 admin 的 /System 共用同一 /Member/Login 入口；代理级权限低于 admin，是「不必破 admin IP 白名单也能进后台」的新候选路径。后台凭据单试优先打代理级账号（若存在）。State:-2 JSON 回显 = 未登录但控制器真实存在（非 404）。**

## ③ 两线登录协议不同构

```
管理线：GET https://103.73.67.194/Member/Login + Host: 17766256-ruj.mm555.co
→ 200 / 7747B，grep textarea = `textarea id="pubkey" style="display: none"`，grep -c 'BEGIN PUBLIC KEY' = 1
→ 口令须 RSA PKCS1_v1_5 加密后 base64 提交

用户线：GET https://9299967204-xy8.mm555.co/Member/Login
→ 200 / 7024B「用户登录」页，无 textarea#pubkey 块
→ 口令明文提交
```

**实证：把管理线 RSA 脚本（正则 `re.search('BEGIN PUBLIC KEY')` 取公钥）直接跑会员线 → `AttributeError: 'NoneType' object has no attribute 'group'`。两线不能共用登录代码，会员线必须另写明文口令版。**

## ④ 会员账号状态沿用
mp555 仍锁号：8 发实测全为 78B `{"State":-1,"Msg":"该帐号已经被锁定，请与上级联系!","Key":"04"}`，登录态 token 回放全部 302。

## 失败常见原因
- 本机裸出口打用户线 → 必然 403/5396 CF challenge，勿误判目标下线
- HK/KR/SG 出口打用户线 → 403 geo/CF 页（10993/5396/10948B），勿误判端口关闭
- /System/SysConfig 偶发 403/11608 = 该出口撞 IP 黑名单页，换 sid 重试
- 管理线单发 000 = CliProxy 出口抖动，重发即可
- 复用 admin RSA 脚本打会员线 → NoneType AttributeError，因会员线无 pubkey 块

## 证伪条件
① 若 HK/KR/SG 任一区对用户线复测返回 200/7024，则「这三区废掉」不成立；② 若 /Agent/Index 在任意真实白名单出口返回 200（而非 302），则「Agent 面仍需登录」不成立；③ 若会员线登录页出现 textarea#pubkey，则「两线协议不同构」不成立。