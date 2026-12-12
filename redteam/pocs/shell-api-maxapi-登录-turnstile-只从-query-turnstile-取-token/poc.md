# SHELL-API/MaxAPI 登录 Turnstile 参数位置与路由挂载差异

## 1. 前置

- 目标 `http://<ip>:3000` 明文网关可达（同族常挂 3000/8080 等高位端口）。
- **零** Cookie / 零 Authorization / 零账号。
- `curl --noproxy '*'` 直连（走平台 mitm 会改写响应）；串行 ≥2.5s，单入口 ≤20 发。
- 不需要真实 Turnstile token；不要尝试用真实 token 完成登录。

## 2. 请求

```bash
B='http://<ip>:3000'; UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) Chrome/131.0.0.0'
C=(--noproxy '*' -sS -m 15 -A "$UA")

# 0) 版本/开关基线
curl "${C[@]}" "$B/api/status"

# 1) 参数位置矩阵（全部应返回同一 55B）
curl "${C[@]}" -X POST "$B/api/user/login" -H 'Content-Type: application/json' \
  -d '{"username":"probe","password":"probe"}' -w '\n[%{http_code} %{size_download}B]\n'
curl "${C[@]}" -X POST "$B/api/user/login?turnstile=" -H 'Content-Type: application/json' \
  -d '{"username":"probe","password":"probe"}' -w '\n[%{http_code} %{size_download}B]\n'
curl "${C[@]}" -X POST "$B/api/user/login" -H 'Content-Type: application/json' \
  -H 'X-Turnstile-Token: zzq' -d '{"turnstile":"zzq","cf-turnstile-response":"zzq"}' \
  -w '\n[%{http_code} %{size_download}B]\n'
curl "${C[@]}" -X POST "$B/api/user/login?turnstile=a&turnstile=b" -H 'Content-Type: application/json' \
  -d '{}' -w '\n[%{http_code} %{size_download}B]\n'

# 2) query 带假 token → 触发真实 siteverify
curl "${C[@]}" -X POST "$B/api/user/login?turnstile=XXXX.DUMMY.TOKEN.XXXX" \
  -H 'Content-Type: application/json' -d '{"username":"probe","password":"probe"}' \
  -w '\n[%{http_code} %{size_download}B]\n'

# 3) 同前缀其它认证路由的挂载差异
curl "${C[@]}" -X POST "$B/api/user/login/2fa" -H 'Content-Type: application/json' -d '{}' \
  -w '\n[%{http_code} %{size_download}B]\n'
curl "${C[@]}" "$B/api/option/" -w '\n[%{http_code} %{size_download}B]\n'
```

## 3. 判据

| 编号 | 请求差异 | 期望 | 含义 |
|---|---|---|---|
| 1 | 无 turnstile | 400 / **55B**「Turnstile token is empty.」 | 中间件在，但读不到空值 |
| 2 | token 放 body / `X-Turnstile-Token` / `cf-turnstile-response` / 重复 query / 数组 | **全部 55B** | 只读 query string 的 `turnstile` 单值，其它位置一律不看 |
| 3 | `?turnstile=XXXX.DUMMY.TOKEN.XXXX` | 400 / **90B**「Turnstile verification failed. Please refresh and try again.」 | 服务端确实调用了 Cloudflare siteverify；官方"永远通过"测试 token 被拒 → 站点密钥非测试模式 |
| 4 | `POST /api/user/login/2fa` | **200 / 63B**「会话已过期，请重新登录」 | 该路由已注册，但**未挂** Turnstile 中间件（逐路由挂载不一致） |
| 5 | `GET /api/option/` | 401 / 158B `AUTH_REQUIRED` | 同站鉴权层本身正常，排除"全站无鉴权" |
| 6 | passkey 登录 | 200 / 80B disabled | 该登录方式未启用 |

55B 与 90B 的差分是**核心判据**：前者是"没读到 token"，后者是"读到了但校验失败"，两者不可互换。

## 4. 常见失败原因

| 现象 | 原因 / 处置 |
|---|---|
| 全部返回 404/HTML | 打到了前端静态站或其它应用端口，先 `/api/status` 认应用与版本 |
| body 里带 token 却仍 55B | 正常现象——本接口只读 query；不要据此判"WAF 拦截" |
| `?turnstile=` 空值也 90B | 该实例把空串也送 siteverify；以 55B/90B 之外的第三档记录 |
| 90B 被当成"绕过成功" | 错：90B 只证明校验在位；真正的旁路要看是否有路由返回业务 JSON |
| 2fa 返回 401 而不是 63B | 该实例已补挂 Turnstile 或已下线 2fa 路由 |
| 响应被压缩/改写 | 走代理了，`--noproxy '*'` 复测 |

## 5. 影响

- 登录人机校验的**参数通道单一且未文档化**：客户端只要漏传 query 参数就被判"token is empty"，而 body/header 的兼容写法全部失效 —— 属实现一致性缺陷，不是绕过。
- `/api/user/login/2fa` 未挂同中间件，说明同一认证族内中间件按路由手工挂载、存在遗漏模式；本轮未取得任何会话（返回"会话已过期"）。
- 定 low：未获得登录态，无可利用的鉴权绕过。

## 6. 边界

- 未使用真实 Turnstile token、未完成登录、未触碰任何用户数据。
- 不要用"官方测试 token 被拒"推断站点一定安全：它只说明校验真实，不说明参数面完整。