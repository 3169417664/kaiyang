# New API 新版会话机制离线伪造判死（task#10 / www.v6k.top）

## 凭据结构（实测 uid=1250）
- access_token: JWT HS256
  header: {"alg":"HS256","typ":"JWT"}
  claims: {"token_use":"access","sid":"<uuid>","uv":1,"sv":1,"iss":"new-api","sub":"1250","aud":["new-api-dashboard"],"exp":<+900s>,"nbf":..,"iat":..,"jti":"<uuid>"}
  签名 32B = HMAC-SHA256(header.payload, key)
- Set-Cookie: new_api_refresh=<sid>.<64字符 base64url>（解码 48B）Path=/api/user/auth; HttpOnly; Secure; SameSite=Strict
  Set-Cookie: new_api_has_session=1 Path=/

## 离线密钥搜索（0 命中）
- 4,851,832 candidates
  - 14,023 精编：random_string / session-secret / session_secret / thisisasecretkey / one-api / oneapi / new-api / newapi / changeme / your_secret_key / SESSION_SECRET + v6k / v6k.top / v6ktop / www.v6k.top / modelhealth / model-health / model-health-reset / model_health_reset / youdianwenhua / ydwh / moxingjiankang / seedance × 2018-2027 与数字符号后缀
  - 4,837,809 系统派生：品牌词 × ["","-","_",".","@","#","!","+"] × (0-99, 1980-2000, 2018-2027, 常见弱数字) × 后缀，含双词组合、大小写变形
- key 派生：raw / sha256 raw / sha256 hex / md5 / md5 hex
- 校验：JWT HMAC-SHA256("header.payload")；cookie HMAC-SHA256/384/512(sid 与 refresh:/rt:/sid:/v1: 等 11 种消息变体)
- 结论：密钥不在已知默认与站点派生空间内 → 倾向部署时随机生成

## 线上伪造对照（全部失败）
| 手法 | 回显 |
|---|---|
| alg=none / None / none+1B 签名 / 缺 sid | 401 invalid access token |
| HS256 空签名 / 空密钥 / 签名段留空 / HS384 空签名 / 无 alg 头 | 401 invalid access token |
| 四段 token（.+extra） | 401 invalid access token |
| 有效 token 改 sub=1 保签名 | 401 invalid access token |
| sk 令牌当 Bearer 打 /api/user/self、/api/channel/ | 401 invalid access token |
| 仅 cookie 打 /api/user/self | 401 invalid access token |
| refresh cookie 截断/篡改/仅 sid/随机 sid+真签名 | 401 Unauthorized |
| refresh 带 evil Origin | 403 AUTH_ORIGIN_FORBIDDEN |
| refresh 带合法 Origin + 正确 cookie | 200 换发新 token |
| logout 后旧 token / 旧 cookie | 401 AUTH_SESSION_REVOKED |
| uid=1250 打 /api/option/、/api/channel/ | 403 AUTH_INSUFFICIENT_PRIVILEGE |

## 判据
命中条件 = 伪造 sub=1 后 /api/user/self 返回管理员资料，或 /api/channel/:id/key、/api/channel/、/api/option/ 泄露明文号池 key/渠道配置。本目标全部未达成。

## 证伪条件
1) 任一入口泄露 SESSION_SECRET/配置/DB option 并可复算出与真实 JWT 一致的签名 → 结论作废。
2) 若 refresh 签名仅由 sid 与常量派生 → cookie 伪造可绕过密钥搜索。

## 联动线索
- /api/option/（RootAuth，现 403）：若会话密钥持久化于 DB option，读到即等于拿到签名密钥。
- refresh cookie 第二段疑为服务端存储随机值哈希，伪造取决于 DB/会话表读取。
- /api/setup 首次安装面（匿名创建 root）本批未见覆盖，属另一条权限生成链路。