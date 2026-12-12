# Starlette/FastAPI CORS 白名单硬编码 localhost 开发源 + allow_credentials=true

## 结论

后端是 Starlette/FastAPI（CORSMiddleware）。生产环境白名单里留着两个开发源：

- `http://localhost:5173`（Vite 默认端口）
- `http://localhost:3000`（CRA/Next 默认端口）

行为特征：

- 任意 Origin（含不在名单里的）都回 `access-control-allow-credentials: true`
- 只有命中白名单才回 `access-control-allow-origin: <该 origin>`
- 预检 200，且 `access-control-allow-methods: DELETE, GET, HEAD, OPTIONS, PATCH, POST, PUT` 全方法放行
- 主域自身 Origin 反而不在名单（回 400 `Disallowed CORS origin`）——典型的开发遗留、上线没清理

风险面：攻击者控制的任意 localhost 页面、本地被投毒的开发服务、或 localhost 域下的页面，都能跨域带凭据读取 `/api/v1/*` 的响应。

## 前置

- 能直连目标。Cloudflare 对 curl 的 TLS 指纹会间歇 RST，**用 python requests 会话**，`verify=False` 亦可。
- 无需账号：预检与 401 响应同样回显 CORS 头。

## 复现

```python
import requests, urllib3
urllib3.disable_warnings()
B = "https://<TARGET>"
S = requests.Session(); S.verify = False

# 1) 预检：白名单命中 + 全方法 + 允许带凭据
r = S.options(B + "/api/v1/admin/users",
              headers={"Origin": "http://localhost:5173",
                       "Access-Control-Request-Method": "DELETE",
                       "Access-Control-Request-Headers": "authorization"},
              timeout=20)
print(r.status_code, r.text)
print(dict(r.headers))

# 2) 阴性对照：非白名单源
r2 = S.options(B + "/api/v1/announcements",
               headers={"Origin": "https://evil.example",
                        "Access-Control-Request-Method": "POST"}, timeout=20)
print(r2.status_code, r2.text, r2.headers.get("access-control-allow-origin"))

# 3) 鉴权接口同样回显 ACAO → 白名单页面可跨域读认证后数据
r3 = S.get(B + "/api/v1/auth/me",
           headers={"Origin": "http://localhost:5173"}, timeout=20)
print(r3.status_code, r3.headers.get("access-control-allow-origin"), r3.text)
```

预期回显：

```
200 OK
access-control-allow-origin: http://localhost:5173
access-control-allow-credentials: true
access-control-allow-methods: DELETE, GET, HEAD, OPTIONS, PATCH, POST, PUT

400 Disallowed CORS origin          # 对照，仍带 allow-credentials: true

401 {"detail":"Not authenticated"}
access-control-allow-origin: http://localhost:5173
```

## 判据

| 现象 | 结论 |
|---|---|
| 预检 200 + ACAO 回显所发 origin + allow-credentials: true | 白名单命中，成立 |
| 任意 Origin 也回 ACAO 且等于该 origin | 可能是反射型更严重（等于 \*，但带凭据） |
| 400 `Disallowed CORS origin` | 精确白名单，记录的 localhost 源有效 |
| 响应无 ACAO | 未命中，换 `http://127.0.0.1:5173` / `https://localhost:3000` 等变体 |

## 失败时的常见原因

- curl 直接打：Cloudflare 按 TLS 指纹重置，看起来像"接口挂了"，换 requests。
- 只测主域 Origin：主域不在名单，会误判"没配 CORS"。必须用 localhost 源。
- 看 `allow-credentials: true` 就下结论：它恒为 true，真正放行与否看 ACAO 是否回显。
- 响应里没有 `Set-Cookie`（Bearer 存在 localStorage）时不要把定级抬高，跨域读不到 Cookie 会话。

## 定级说明

当前实测登录不下发 Set-Cookie，会话凭据在 localStorage，故 localhost 页面只能读匿名/401 响应；一旦后端改为 Cookie 会话即升级为可利用的跨域取数。
