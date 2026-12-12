# Keycloak 开发环境 realm：DCR 读端点零鉴权 + 通配/第三方 OAuth 回调

## 前置指纹
```
GET /auth/realms/<REALM>
→ 200 {"realm":"<REALM>","public_key":"MIIBIjANBgkq..."}
```

## 核心请求（零 Authorization / 零 Cookie）
```
GET /auth/realms/<REALM>/clients-registrations/openid-connect/cli-web-oba
Host: <IDP_HOST>

HTTP/1.1 200 OK (533B)
{"redirect_uris":["http://*","https://*"],
 "token_endpoint_auth_method":"client_secret_basic",
 "grant_types":["authorization_code","refresh_token"],
 "client_id":"cli-web-oba",
 "client_secret":"<REDACTED>",
 "client_name":"SIOBA Open Banking",
 "subject_type":"public",
 "client_secret_expires_at":0,
 "registration_client_uri":"https://<IDP_HOST>/auth/realms/<REALM>/clients-registrations/openid-connect/cli-web-oba"}
```

同法另两个 client：
- `cli-web-gce` → 200/3021B：redirect_uris 含 60+ 内网开发主机
  （`sinbc-gfpj01..11.des.<corp>/*`、`sigcx01..13.esteiras.des.<corp>/*`、
  `http(s)://172.16.140.21-25/206-210/*`、`http://localhost:4200/*`）+ 明文 secret；
- `cli-mob-nbc` → 200/721B：grant_types `[authorization_code, password, client_credentials, refresh_token]`，
  redirect_uris 含 `br.gov.<org>.app:/oauth2Callback` 与 **第三方托管** `https://oauth.pstmn.io/v1/callback`。

## 阴性对照
```
GET .../clients-registrations/openid-connect/cli-web-zzznotexist9a2f
→ 401 {"error":"invalid_token","error_description":"Not authorized to view client..."}
```
同 realm 的 cli-web-gsj-prec / cli-web-wic 亦 401 → 不是全站 DCR 裸奔，
而是这些 client 的注册记录/策略配置导致匿名可读（本实例多 client 命中，说明 realm 策略整体过松）。

## 判据
1. 无 Authorization 得 200，正文含 client_secret；
2. 随机 client 得 401；
3. redirect_uris 出现 `http://*` / `https://*` 通配或第三方回调域名。

## 影响
- 明文 client_secret（client_secret_expires_at=0，永不过期）泄露；
- 通配 redirect_uri → 任意 http/https 源可作为 OAuth 回调，配合受害者登录可投递授权码；
- 第三方托管回调（Postman Echo）可直接接收 code；
- 移动/Web client 开放 password + client_credentials grant；
- 60+ 内网开发主机、私网 IP 网段泄露。

## 未证实项
- 未验证 secret 能否换到 access_token（需测 client_credentials）；
- 未实施授权码劫持（需受害者交互）。
→ 因此按信息泄露/配置缺陷 medium 登记，不外推账号接管。

## 失败排查
| 现象 | 原因 |
|---|---|
| 401 | DCR 已关闭 / client 名不对 / 已修复 |
| 404 | realm 名不对 |
| 边缘挑战页 | 需 --resolve 直连源站或原生 TLS |
| 200 但无 secret | public client |