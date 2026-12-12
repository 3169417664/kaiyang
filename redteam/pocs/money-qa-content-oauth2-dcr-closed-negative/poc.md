# 结论（阴性）：qa-content.money.com 的 oauth2/v1 不是开放 DCR，匿名无法取得 MCP Bearer

## 端点×方法×状态×体积×md5（2026-11-12 i21998，11 发，串行 ≥2.5s）
| endpoint | method | status | size | md5_12 | note |
|---|---|---|---|---|---|
| /wp-json/ | GET | 200 | 873983 | 031c18b7b7a2 | root index（qa 独有 846 route / 31 ns） |
| /wp-json/oauth2/v1/oauth/register | OPTIONS | 200 | 179 | ae2e1a89ba91 | methods=[POST]，无 WWW-Authenticate、无参数 schema |
| /wp-json/oauth2/v1/oauth/register | POST {} | 401 | 185 | 37b763cfbf36 | rest_forbidden：requires authenticated administrator (WP Application Password) |
| /wp-json/oauth2/v1/oauth/register | POST {client_name,grant_types}（缺 redirect_uris） | 401 | 185 | 37b763cfbf36 | 与空体逐字节相同 → permission 先于参数校验 |
| /wp-json/oauth2/v1/oauth/token | POST client_credentials | 400 | 81 | 910821c6f2ae | unsupported_grant_type / grant_type not supported |
| /wp-json/oauth2/v1/oauth/token | POST 空体 | 400 | 81 | 910821c6f2ae | 同上 |
| /wp-json/money-wp-mcp/v1/tools | GET | 200 | 7637 | ef68202c1d0a | 匿名 tool schema（7 工具，已知低危信息面） |
| /wp-json/money-wp-mcp/v1/tools/post_search?search=zzPROBE21998 | GET（Bearer zzPROBE21998） | 401 | 125 | d332ab1734e4 | flagship_mcp_unauthorized / invalid_token |

## 判据要点
- **不是** rest_missing_callback_param：匿名 POST 直接被 permission_callback 拦，401 文案点名 WordPress Application Password；因此「补齐 redirect_uris 就能注册」的思路不成立，无需尝试创建 client。
- token 端点对 client_credentials 不实现（插件只支持 authorization_code），且 authorize 对未知 client_id 报 invalid_client（fact#21962）→ 无既有 client 凭据则整条 OAuth 链死路。
- MCP tool 调用 401 invalid_token 说明 token 是真校验，不是任意 Bearer 放行；schema 匿名可读只是信息泄露面。

## 重开条件
qa 部署变更（插件改为开放 DCR / 新增 client_credentials / 出现新 client_id）、拿到任一 admin Application Password 或 OAuth client 凭据、money-wp-mcp 鉴权改弱、oauth2/money-wp-mcp 同步到 content。

## 环境注意
qa-content.money.com DNS 只有 AAAA（2a04:fa87:fffd::c000:429a → moneycom-preprod.go-vip.net），curl 必须 `--ipv4 --max-time 40`，首次连接常 20s 超时，重试即 200（7-16s）。
