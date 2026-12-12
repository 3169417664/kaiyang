# 登录接口 password 字段无类型校验 → 未捕获异常 500，与 FastAPI 原生校验分支形成两套错误模型指纹

## 0. 这条能干什么（价值定位，别当高危）
单独看危害低：500 响应体不含堆栈、不含 SQL/路径，**无数据外泄**。
真正的价值是三件事：
1. 该接口的鉴权分支**没有被统一异常兜底短路** —— 401 是真实口令比对后的结果，为后续弱凭据验证的可信度提供依据；
2. 存在 `{"code":500,"msg":"Internal Server Error","data":null}` 这套**与 FastAPI 原生 `{"detail":...}` 并行**的自定义异常包装模型，是识别该团伙私有实现的稳定指纹（用于跨站归因/同源判定）；
3. `password` 字段缺失时走 401 而非 422，说明字段读取用 `.get()` 容错，类型校验只对 body 整体生效，**逐字段无 schema 约束**。

## 1. 前置条件
- 零账号 / 零 Cookie / 零 Token / 零 Authorization
- 目标 443 可达，`curl -k --noproxy '*'` 直连
- 串行间隔 ≥2.05s（该站有 per-username 计数，见判据 429 分支）

## 2. 复现命令

```bash
H=https://<target-host>
J='Content-Type: application/json'

# ① 基线：字符串口令错误 → 401 + FastAPI 原生 detail 结构
curl -sS -k --noproxy '*' -H "$J" \
  -d '{"username":"admin","password":"__wrong_probe_1__"}' "$H/api/auth/login" \
  -w '\n[%{http_code} %{size_download}]\n'

# ② 核心判据：password 传非字符串（null / [] / true）→ 500 + 自定义错误包装
for v in null '[]' true; do
  curl -sS -k --noproxy '*' -H "$J" \
    -d "{\"username\":\"admin\",\"password\":$v}" "$H/api/auth/login" \
    -w " [%{http_code} %{size_download}]\n"
  sleep 2.1
done

# ③ 对照：body 整体类型错误才走 FastAPI 422 校验分支
curl -sS -k --noproxy '*' -H 'Content-Type: application/x-www-form-urlencoded' \
  -d 'username=admin&password=__wrong_form__' "$H/api/auth/login" \
  -w '\n[%{http_code} %{size_download}]\n'

# ④ 对照：password 字段缺失 → 401（不是 422）
curl -sS -k --noproxy '*' -H "$J" -d '{"username":"admin"}' "$H/api/auth/login" \
  -w '\n[%{http_code} %{size_download}]\n'
```

## 3. 判据表（五种响应态互不重叠）
| 请求形态 | 状态码 / 体积 | 响应体 | 含义 |
|---|---|---|---|
| `password` = 错误字符串 | `401 / 37B` | `{"detail":"用户名或密码错误"}` | FastAPI 原生业务失败 |
| `password` = `null` / `[]` / `true` | `500 / 54B` | `{"code":500,"msg":"Internal Server Error","data":null}` | **业务层未捕获异常 + 自定义包装器**（三者逐字节相同） |
| form-urlencoded + form body | `422 / 140B` | `{"detail":[{"type":"dict_type","loc":["body"],"msg":"Input should be a valid dictionary",...}]}` | FastAPI 原生校验分支（body 整体类型错） |
| 空 form body | `422 / 82B` | `{"detail":[{"type":"missing","loc":["body"],"msg":"Field required",...}]}` | 同上 |
| 缺 `password` 字段 | `401 / 37B` | `{"detail":"用户名或密码错误"}` | 字段用 `.get()` 容错，不是 422 |
| 同用户名高频重试 | `429 / 52B` | `{"detail":"登录尝试过多，请 NNN 秒后重试"}` | per-username 计数，与 WAF 无关 |

同一时间窗内这些可区分响应态并存 ⇒ 排除统一拦截层/WAF 伪造，请求确实穿透到应用层。

## 4. 结论怎么用
- 若 `password` 传 `null/[]/true` 返回 `422`（标准参数校验）或与字符串口令同形的 `401/37B` → **不成立**，说明逐字段有 schema 约束或异常被兜底。
- 命中 `500 + {"code":500,...}` 后，可把这个错误信封形状当作**同类私有实现的归因指纹**：同一团伙其它站点登录面若也出现 `{"code","msg","data"}` + FastAPI `{"detail"}` 并存，可判同源。
- 反过来，这条也**否定**了「401 是异常兜底假象」的可能 —— 后续做弱凭据验证时，401 可信。

## 5. 失败时的常见原因
1. 用 `Content-Type: application/json` 但 body 写成 form 串 → 直接落 422 分支，看不到 500。
2. body 里用字符串 `"null"` 而不是 JSON 的 `null` → 走正常口令比对，回 401，误判为「类型校验存在」。
3. 同一 username 连发过快 → 429 打断证据链；必须先做 401 基线，再隔 ≥2s 发类型变体。
4. 走了代理/被 WAF 改写：500 会变成 502/403，或体积变化。必须 `--noproxy '*'`。
5. 把 500 当作可利用漏洞（想找堆栈/注入）：本类包装器不吐堆栈，继续深挖通常无收益。