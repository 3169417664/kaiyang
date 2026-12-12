# 跨环境 JWT HS256 签名密钥复用（prod / dev 互认）

## 一句话
prod 与 dev 用同一把 HS256 密钥，各自签发的 token 在对方环境都能过 `jwt.verify`；
但两边账号库/会话表是分开的，所以"签名互通"≠"会话通用"，要判到会话层才能定性影响。

## 前置条件
1. 目标存在生产/开发双 API 域名（`api.<主域>` 与 `api-dev.<主域>`），同一套后端（本目标为 NestJS + Sequelize）。
2. 开发环境允许自助注册：POST `/api/v1/user/sign-up` 即下发 accessToken，无需邀请码/邮箱核验。
3. 请求必须带浏览器 UA + 主域 `Origin`/`Referer`，否则 Cloudflare 直接 403（前端有 CORS 白名单）。
4. 准备一个"故意用错密钥签的对照 token"，用于证明 oracle 有效性（缺这步结论不成立）。

## 关键：零破坏验签 oracle
`POST /api/v1/user/verify-forget-password` 的服务端处理顺序为：

```
jwt.verify(token)  →  password 必填校验  →  按 userId 查库  →  改密
```

因此把 `password` 置空时，请求会在"必填校验"处短路，**永远到不了改密**，但签名是否有效已经判定完毕。三种回显互斥：

| 场景 | 响应 | 含义 |
|---|---|---|
| 签名有效 + password 空 | `404 {"data":{},"errors":{"statusCode":404,"error":"PASSWORD_NOT_FOUND_ERROR","message":"password is required","code":3120}}` | 验签通过 |
| 签名无效 + password 空 | `500 {"error":"InternalServerError","message":"invalid signature","code":1004}` | 验签失败 |
| 签名通过但账号不存在（带有效密码） | `400 {"error":"UserNotExists","message":"User does not exists","code":3005}` | 跨环境账号库分离 |

请求体只放 `newPasswordKey`（放 token 原文）和 `password`；`Authorization: Bearer` 头对某些路径可省略，带上更稳。

## 复现步骤

### 0. 对照（必做）
用任意错误密钥（如 `supersecret`）对 dev token 的 claims 做 HS256 重签，打 PROD：

```bash
python3 - <<'PY' > /tmp/tok_wrong.txt
import hmac, hashlib, base64, json, time
def b(x): return base64.urlsafe_b64encode(x).rstrip(b'=')
hdr = b(json.dumps({"alg":"HS256","typ":"JWT"}, separators=(',',':')).encode())
pl  = b(json.dumps({"userId":709,"iat":int(time.time()),"exp":int(time.time())+3600},
                   separators=(',',':')).encode())
sig = b(hmac.new(b"supersecret", hdr+b"."+pl, hashlib.sha256).digest())
print((hdr+b"."+pl+b"."+sig).decode())
PY

UA='Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 Chrome/131.0.0.0 Safari/537.36'
curl -sk -X POST "https://api.<主域>/api/v1/user/verify-forget-password" \
  -H 'Content-Type: application/json' -H "Origin: https://<主域>" -H "Referer: https://<主域>/" \
  -H "User-Agent: $UA" \
  -d "{\"newPasswordKey\":\"$(cat /tmp/tok_wrong.txt)\",\"password\":\"\"}"
# 期望 500 invalid signature (1004)
```

记为 **Exp-A**。若 Exp-A 不是 1004 而是 404，说明 password 校验早于验签，此 oracle 对本目标不适用，换端点。

### 1. 正向：dev token → PROD
dev 注册拿 `DEV_TOKEN`（记下 payload 里的 userId），原样作为 `newPasswordKey` 打 PROD，`password:""`。

- `404 / code 3120` ⇒ **生产用 dev 签发时的同一把密钥验签成功** ⇒ 密钥共享成立。
- 用 2–3 个不同 dev 账号各测一次，排除偶发。

### 2. 反向：prod token → DEV
把 PROD 账号的 accessToken 打 DEV 同接口，`password:""`。

- `404 / 3120` ⇒ 双向共享（不只是 prod 接受 dev，而是同一把密钥）。
- 换 `password:"任意强密码"` 再发一次：`400 UserNotExists(3005)` ⇒ 签名过了，但 dev 库里没有这个 userId ⇒ 账号库独立。

### 3. 会话层是否可用（决定影响等级）
```
GET https://api.<主域>/api/v1/user            Authorization: Bearer <dev token>   → 401 InvalidToken(3025)
POST https://api.<主域>/api/v1/user/send-mobile-otp  Authorization: Bearer <dev token>
    200 {"message":"OTP sent successfully"}  ⇒ 该 userId 在目标环境存在
    401 InvalidToken(3025)                   ⇒ 该 userId 在目标环境不存在
```
- 若 `/user` 返回 200 且带用户信息 ⇒ 直接构成跨环境会话劫持，转入 ATO 链。
- 若全部 401，但 `send-mobile-otp` 对某些 id 为 200 ⇒ 会话不可用，但可借 verify-forget-password 去改"对方环境同 userId 账号"的口令 → 需逐个确认 userId 碰撞。

### 4. 排除 username claim 假设
`claim` 是 `userId` 不是 `username`：在 dev 注册与 prod 目标**同名**的 username，打 PROD `/user` 仍 401 3025。不要用同名账号推"已碰撞"。

### 5. 密钥是否可猜（决定是"弱密钥"还是"纯隔离缺陷"）
对 prod token 的 `header.payload` 做 HMAC-SHA256 与签名段逐字节比对，跑针对性字典（站点名/主域/品牌变体/年份后缀等）。本目标 3362 个候选零命中 ⇒ 密钥不弱，条目价值在隔离性而非伪造。

## 判据速查
- `3120` = 签名通过（且 password 缺失）
- `1004 invalid signature` = 签名失败
- `3005 UserNotExists` = 签名通过但账号不在本环境
- `3025 InvalidToken` = 会话层拒绝（与签名无关）

## 影响定性与写法
- 只做到 1/2 步：**认证隔离失效（medium）**——生产接受开发侧签发的令牌，等同治理与轮换隔离破口；一旦 dev 密钥/仓库泄露，直接影响 prod 签名面。
- 做到 3 步且 `/user` 200：升级为 critical（跨环境会话接管）。
- 做到 3 步发现有同 userId 账号且可改密：cross-env ATO。
- 本目标实测止于第一种：dev userId 708–713 在 prod 无对应账号，prod 21417 在 dev 亦 UserNotExists，全程仅自建账号，未触真实用户。

## 与既有知识的关系
- 同目标 `havanafortuna-verify-forget-password-session-jwt-any-revoked`（id 825）：那条打的是"该接口接受任意会话 JWT（含已吊销）改密"，是**凭据校验缺失**；本条打的是**跨环境密钥复用**。两者叠加时，跨环境 token 若能对上 userId 即可改密，故本条可作为 825 的放大器。
- 通用打法参考「NestJS 管理后台 JWT 弱密钥 supersecret 差分回显坐实」条目：差分对照思路同源，但那条落在伪造而非跨环境。