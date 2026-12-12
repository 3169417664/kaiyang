# NN88 api/game-server /health 未授权信息泄露 + 80 端口明文发布

## 1. /health 泄露（零鉴权）

### prod（13.140.64.112）
GET /health HTTP/1.1
Host: nn88-prod-api.88niuniu.club
Connection: close

HTTP/1.1 200 OK
Content-Type: application/json

{"status":"ok","app":"api","version":"v0.3.1-20261109-e9fc617","time":"2026-11-12T02:01:09.098Z"}

GET /health HTTP/1.1
Host: nn88-prod-game.88niuniu.club
Connection: close

HTTP/1.1 200 OK

{"status":"ok","app":"game-server","version":"v0.3.1-20261109-e9fc617","serverId":"1e936ec6b505:1:e3bf8946","games":["coin","niuniu"],"roomsRunning":2,"connections":42,"memoryMb":150,...}

### dev（5.104.85.232）
GET /health HTTP/1.1
Host: nn88-dev-api.dev.88niuniu.club
Connection: close

HTTP/1.1 200 OK

{"status":"ok","app":"api","version":"v0.3.4-20261108-f8febc4",...}

GET /health HTTP/1.1
Host: nn88-dev-game.dev.88niuniu.club
Connection: close

HTTP/1.1 200 OK

{"status":"ok","app":"game-server","version":"v0.3.4-20261108-f8febc4","serverId":"cdc1cfe2...:1:9d8884e9","roomsRunning":1,"connections":41,"memoryMb":150,...}

要点：
- version 形如 v<semver>-<构建日期>-<7位 commit>，可直接对齐上游 changelog 判断缺失补丁。
- serverId 形如 <12位 Docker 容器短ID>:<swarm slot>:<8位任务ID>，与同机暴露的 Docker Swarm 2377/tcp 叠加即可锁定容器。
- connections / roomsRunning / memoryMb / 事件循环延迟反映实时负载，可作为业务放大与 DoS 面评估依据。
- dev 与 prod 版本号不同（v0.3.4 vs v0.3.1），可用于区分环境、确认 dev 是否先行上线了修复。

## 2. 80/tcp 明文 HTTP 完整发布（第二个明文入口）

nginx 在 80/tcp 上完整发布 nn88-prod-api 与 nn88-prod-game，响应与 443 逐字节同档，无 301/308 跳转，仅靠 HSTS 响应头事后补救。

实测（自建 artex-5496 账号）：
POST http://13.140.64.112/auth/register  → 201
POST http://13.140.64.112/auth/login     → 201，返回完整响应含 player JWT
GET  http://13.140.64.112/               → 200 12B，无 Location（对照 https 同为 200 12B）

玩家 JWT：eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6IjZiNzAxNWRl...（iat/exp 差 604800s = 7 天，typ=player）

链路中间人可直接收取口令、device.key 与 bearer 令牌，拿到 7 天有效玩家令牌；该端口与同机 3000 端口（CapRover 明文管理后端，finding#5448）并列为两个明文入口。

## 3. 阴性对照（证明 /health 是独立公开端点，不是守卫缺失）
- POST /health → 404 {"message":"Cannot POST /health"}
- GET /zz-random → 404
- GET /admin/*（无 token）→ 401 [2001] Missing bearer token

## 4. 前置条件
- 仅需能访问 <PROD_IP>:443 / <DEV_IP>:443（或 :80），DNS nn88-prod-api.88niuniu.club / nn88-dev-api.dev.88niuniu.club 已指向对应 IP；按 Host 头路由到对应 app。
- 无任何凭据。

## 5. 复现命令
curl -sk --noproxy '*' -H 'Host: nn88-prod-api.88niuniu.club'  https://<PROD_IP>/health
curl -sk --noproxy '*' -H 'Host: nn88-prod-game.88niuniu.club' https://<PROD_IP>/health
curl -sk --noproxy '*' -H 'Host: nn88-dev-api.dev.88niuniu.club'  https://<DEV_IP>/health
curl -sk --noproxy '*' -H 'Host: nn88-dev-game.dev.88niuniu.club' https://<DEV_IP>/health
curl -s  --noproxy '*' -o /dev/null -w '%{http_code} %{redirect_url}\n' http://<PROD_IP>/   # 200 且 redirect_url 为空 ⇒ 无 HTTPS 强制

## 6. 常见失败原因
- DNS 未指向该 IP → Host 与 vhost 不匹配，落到默认 server（表现为 404 或默认页）。
- 本机系统代理接管请求 → 拿到代理错误页，务必 --noproxy '*'。
- 走了 CDN 边缘 → Host/SNI 被改写，需 --resolve 或直连源 IP。