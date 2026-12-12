# RefillArena POST /api/login —— 缺 password 字段 → 500 空体

## 前置条件
- 目标：`https://refillarena.com`（Next.js + NextAuth + MongoDB 自研礼品卡电商）。
- 零账号、零 Cookie、零 Authorization 即可触发；只需一个**格式合法的 email 字面量**（用自建账号，别用他人邮箱）。
- **必须直连**：`curl --noproxy '*'` / `requests.Session(trust_env=False)`。该站经平台代理 TLS 握手失败（SSLEOFError），走代理会得到 000 或改写后的假响应。
- `allow_redirects=False` / `curl` 不加 `-L`，避免把 500 跟随成别的形态。

## 请求（4 发差分，缺一发就会误判）

| # | 请求体 | 期望响应 | 作用 |
|---|---|---|---|
| 0 | `{"session":"<32hex>:<96hex>"}` | `400` / 31B / `{"message":"Email is required"}` | 阴性对照：缺 email 走规范校验分支 |
| 1 | `{"email":"<own>","session":"<32hex>:<96hex>"}` | `500` / **0B** / 无 content-type | 主判据：有 email 但无 password |
| 2 | `{"email":"<own>","password":"<正确口令>"}` | `200` / 259B / `{"message":"Logged in Successfully","user":{...},"session":"<32hex>:<96hex>"}` | 阳性对照：排除站点故障/统一拦截 |
| 3 | `{"token":...}` 或 `{"sessionToken":...}` | 同 #0（400/31B 同一文案） | 证明 #0 与具体字段名无关，分叉点在「有没有 email」 |

```bash
B=https://<target>; J='Content-Type: application/json'
# 0) 阴性基线
curl -sS --noproxy '*' -D- -o /dev/null -X POST "$B/api/login" -H "$J" \
  -d '{"session":"<REDACTED>"}' -w '\n%{http_code} %{size_download}\n'
# 1) 主判据
curl -sS --noproxy '*' -D- -o body.bin -X POST "$B/api/login" -H "$J" \
  -d '{"email":"<own-test-account@example.com>","session":"<REDACTED>"}' \
  -w '\n%{http_code} %{size_download}\n'
xxd body.bin | head        # 期望：空文件
# 2) 阳性基线
curl -sS --noproxy '*' -X POST "$B/api/login" -H "$J" \
  -d '{"email":"<own-test-account@example.com>","password":"<REDACTED>"}' \
  -w '\n%{http_code} %{size_download}\n'
```

## 判据
- **命中**：`HTTP 500` + `content-length: 0` + 无 `content-type` + 空 body，且同轮 400/31B 与 200/259B 两条对照均成立。
- **不成立**：返回 `400 {"message":"Password is required"}` 之类的规范校验 ⇒ 服务端有字段守卫，本条形态不存在。
- **误判排除**：只做 #1 就下结论是不合格的 —— 必须同时有 #0（走的不是 404/统一拦截）与 #2（同一时刻服务可用）。
- 字节数口径：`{"message":"Email is required"}` 在本 finding 记为 31B，kb#1012 记为 32B（计长口径/尾换行差异），判读以**文案**为准，别死抠 1 字节。

## 影响判定（为什么是 low）
1. 零数据回显：`content-length:0`，无栈信息、无字段名、无内部路径。
2. 零状态变更：不建单、不签发会话；同端点匿名/伪凭据恒 400/401，不是鉴权绕过。
3. 真实价值是**指纹**：与本站 `/api/mail` 空 body 500、`/api/esim-usage` 空 body 500、`/api/users/order-details` 数组入参 500（kb#27387）、`/api/orders/{key}/invoice` CastError（kb#1149）同属一族 —— 服务端未对入参做存在性/类型守卫，异常直接落到框架兜底层。可据此推断哪些 handler 没有统一错误处理，进而去找**带回显**的同类分支。

## 未定性项（诚实标注，别当成已知结论）
原始证据只做了 **1 次** 带 `session` 的缺 password 请求，**没有**做「`{"email":"<own>"}` 完全不带 session/password」的纯对照。因此目前无法二分：
- 若纯对照返回 `500` ⇒ 缺陷是「**缺 password 就 500**」的一般性错误处理缺陷，与 session 无关；
- 若纯对照返回 `400` ⇒ 缺陷应重新表述为「`session` 字段触发异常」，代码分支指向另一处。

补测一发即可定论（同样 4 发结构，只把 #1 的 body 换成 `{"email":"<own>"}`），结论回填本条。

## 常见失败原因
- **走代理**：该站经平台代理 TLS 握手失败；curl 忘加 `--noproxy '*'` 会得到 000，误判为「不存在该缺陷」。
- **用了不存在/格式非法的 email**：可能提前短路在 email 校验分支，回 400 而不是 500。
- **带 `-L` 跟随重定向**、或只看最后状态码，把 500 吞掉。
- **只打一发**：没有 400/31B 阴性对照就无法排除「路由不存在」或「统一 500 拦截」。
- 站点做了错误归一化（500 变 400 带 `{"message":"..."}`）⇒ 形态消失，属修复。

## 关联
同一 `POST /api/login` 上的**另一个独立缺陷**（不同机制，别混为一条）：kb#1012 零凭据邮箱枚举双信道（三态文案 29B/33B/50B + bcrypt 时延差 ~82ms）。本条不提供枚举能力，也不依赖枚举。
同族「未捕获异常 500」跨目标样本：kb#958（HcApi 数组参数）、kb#1347（Django 礼品卡兑换 code 非字符串）、kb#1074（buycard Telegram initData hash 数组）。