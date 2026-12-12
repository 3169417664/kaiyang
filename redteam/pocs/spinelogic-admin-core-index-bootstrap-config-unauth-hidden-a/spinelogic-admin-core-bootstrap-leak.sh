## 观察面（零凭据，单发 GET）

请求：

    GET / HTTP/1.1
    Host: 168.205.66.212:2083
    User-Agent: <ARTEX_UA>
    Accept: */*
    Connection: close

响应（节选）：

    HTTP/1.1 200 OK
    Server: Kestrel
    Strict-Transport-Security: max-age=2592000

    <title>Admin Core - SpinLogic.Admin.Core</title>
    ...
    const adminCore = {
      "localGateway":  "https://168.205.66.212:2083",
      "globalGateway": "https://168.205.66.212:2083",
      "casinoParameters": {
        "AdminUrl": "https://mccoreonbweb.oreonbet.com/MCCORAXRPYEVMACHSUIW",
        "CasinoId": 1
      },
      "appsettings": {
        "loginurl":   "https://mccoreonbweb.oreonbet.com/MCCORAXRPYEVMACHSUIW/net/login.aspx",
        "sessionurl": "https://mccoreonbweb.oreonbet.com/MCCORAXRPYEVMACHSUIW/net/accessdenied.asp",
        "logouturl":  "https://mccoreonbweb.oreonbet.com/MCCORAXRPYEVMACHSUIW/net/logout.aspx",
        "casinoAlias": ""
      },
      "ipAddress": "23.83.227.164"
    };

泄露项 → 利用价值：

| 字段 | 价值 |
|---|---|
| casinoParameters.AdminUrl 中的虚拟目录 `MCCORAXRPYEVMACHSUIW` | 不可猜的隐藏后台路径；此前对该主机的常规 404 探测完全打不到 |
| appsettings.loginurl / sessionurl / logouturl | 后台 WebForms 完整入口与登出动作（会话固定/CSRF 面定位） |
| CasinoId=1 | 多租户标识，后续 API 调用/数据越权测试的必需参数 |
| localGateway / globalGateway | 内部网关地址，可作为后续 SSRF 或内网横向的落点候选 |
| ipAddress=23.83.227.164 | 后台自报出口 IP，与目标业务段不同 → 说明存在独立出款/运维网段 |

## 三步判据

1. `GET /` → 200 + `Server: Kestrel` + 正文含 `const adminCore` = 未鉴权 bootstrap 配置泄露成立。
2. 对照 `GET /api/casino-service/casino/`（无 Authorization）：

       HTTP/1.1 401 Unauthorized
       Content-Length: 29

       Authorization header required

   → 接口层鉴权正常，本漏洞定性为 **info-leak/low**，不要升级描述为越权或 RCE。
3. 用泄露的 AdminUrl 打一次登录页确认真实性：

       GET /MCCORAXRPYEVMACHSUIW/net/login.aspx HTTP/1.1
       Host: mccoreonbweb.oreonbet.com

       HTTP/2 302
       location: /MCCORAXRPYEVMACHSUIW/net/redirect.aspx
       set-cookie: ASP.NET_SessionId=...; secure; HttpOnly

   跟随 redirect.aspx（200）回显：
   `window.parent.location.href='https://authentication.services-games.com/app/services-games_<brand>_1/<kid>/sso/saml'`
   → 该后台身份认证走 Okta SAML SSO，表单爆破无意义，后续需要合法 IdP 账号或凭证泄露。

## 归因

TLS 证书 CN/SAN = `*.oreonbet.com`，坐实 :2083 主机属于该品牌自有基础设施，而非第三方托管噪音。

## 溯源

2026-11-11 04:16–04:20 (UTC+8)，task#75 work agent 于平台执行机直接发起 HTTPS（`curl --noproxy '*'` 直连，另用 python socket 探针交叉验证端口），全程无 Cookie / 无 Token / 无账号。
