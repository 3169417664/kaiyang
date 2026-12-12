# Cloudflare Access 资源元数据（RFC 9728）匿名泄露：团队域 + Access AUD/kid + 机器身份配置

## 前置
- 目标由 Cloudflare Access 保护：任意受保护路径返回 302 到
  `https://<team>.cloudflareaccess.com/cdn-cgi/access/login/<app>?kid=<64hex>&meta=<JWT>&redirect_url=...`
- 无需账号 / Cookie / Authorization / 客户端证书

## Step 0 · 取线索源头（Www-Authenticate 的原文路径是唯一正确形态）

    curl -sS -i --max-time 20 -A "$UA" https://<app>/<any-protected-path>

期望：

    HTTP/2 302
    content-type: text/html; charset=UTF-8
    location: https://<team>.cloudflareaccess.com/cdn-cgi/access/login/<app>?kid=<64hex>&meta=<JWT>&redirect_url=%2F<any-protected-path>
    www-authenticate: Cloudflare-Access resource_metadata="https://<app>/.well-known/cloudflare-access-protected-resource/<any-protected-path>"
    set-cookie: CF_AppSession=<...>; Path=/; Secure; HttpOnly

路径片段是 `cloudflare-access-protected-resource`（**单数 resource**）。
必须以响应头里的原字节为准：少一个字符、写成复数 `resources`、去掉资源路径后缀、
或把 host 换成 team 域同名路径，全部 404（本次 9 个变体已逐一证否）。

## Step 1 · 零凭据取元数据

    curl -sS -i --max-time 20 -A "$UA" -H 'Accept: application/json' \
      "https://<app>/.well-known/cloudflare-access-protected-resource/<any-protected-path>"

命中回显（HTTP/2 200，application/json; charset=utf-8，约 0.5KB）：

    {"resource":"https://<app>/<any-protected-path>",
     "protected":true,
     "team_domain":"<team>.cloudflareaccess.com",
     "authorization_servers":["https://<team>.cloudflareaccess.com"],
     "authentication_methods":[{"name":"cloudflared",
        "description":"Use `cloudflared access curl` to make the request to the protected resource...",
        "documentation":"https://developers.cloudflare.com/cloudflare-one/tutorials/cli/"}]}

## Step 2 · 解码 meta JWT（价值更高的一半）

payload 是明文，不需要密钥：

    python3 -c 'import base64,sys,json;p=sys.argv[1].split(".")[1];p+="="*(-len(p)%4);print(json.dumps(json.loads(base64.urlsafe_b64decode(p)),indent=1,ensure_ascii=False))' '<meta>'

典型 payload：

    {"type":"meta",
     "aud":"<64hex，即该 Access 应用的 AUD>",
     "hostname":"<app>",
     "redirect_url":"/<any-protected-path>",
     "service_token_status":false,
     "is_warp":false,
     "is_gateway":false,
     "auth_status":"NONE",
     "mtls_auth":{"cert_presented":false,"auth_status":"NONE"},
     "real_country":"<CC>"}

## 判据（三件套同时成立）

1. Step 0 的 302 带 `www-authenticate: Cloudflare-Access resource_metadata="..."`；
2. Step 1 返回 200 + JSON，`protected:true` 且 `team_domain` 是真实团队域；
3. 阴性对照全 404：复数 `.../protected-resources/<path>`（含 / /api / api/admin/ / 完整路径四种后缀）、
   单数但无资源后缀、`/.well-known/oauth-protected-resource/<path>`、`/cdn-cgi/access/protected-resources`、
   team 域同名路径（含 ?path=）。

## 泄露了什么 / 没泄露什么

- 泄露：组织 Cloudflare Zero Trust 团队域、Access 应用 AUD、kid、authorization_servers，
  以及 `service_token_status=false` / `cert_presented=false` 这类「未启用服务令牌、未要求 mTLS」的机器身份配置。
- 未泄露：token_endpoint、jwks_uri、scopes、Access 策略明细、任何凭据或私钥
  → 这是信息泄露面，**不是认证绕过**。按 RFC 9728 该端点本就设计为匿名可发现，定级 low。
- 实际价值：① 团队域 → 仿真 CF Access 登录页做定向钓鱼、社工、枚举该团队其它应用；
  ② AUD/kid → 构造/校验针对该应用的 Access 断言时的 audience 绑定材料；
  ③ 直接读出「该应用只靠交互式 IdP 登录、无机器身份二因子」。

## 失败时的常见原因

- 路径不是从 `www-authenticate` 原字节抄的 → 404（最常见）；
- 前置还有自建 WAF/反代把 `/.well-known/*` 吃掉 → 可退而只从 302 location 读团队域（信息量减半）；
- 目标根本没用 Access（直接 200 业务页 / 302 到别处）→ 本条不适用；
- 走记录型/mitm 代理导致响应被改写 → 一律 `curl --noproxy '*'` 直连。