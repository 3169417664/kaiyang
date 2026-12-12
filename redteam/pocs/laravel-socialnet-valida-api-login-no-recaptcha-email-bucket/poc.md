# Laravel 后台 /api/login：CAPTCHA 只在 Web 侧生效 + 节流按 email 分桶

## 1. 目标画像（判型用）

- 框架：Laravel（校验错误结构 `{"status":false,"error_message":{"<field>":["<msg>"]}}`，西语提示 `Este campo es requerido`）。
- 业务模板：Socialnet / Valida 系列后台。
- 同一站有两套登录面：
  - Web：`/admin/login`，表单里带 `recaptcha_token`，页面加载 reCAPTCHA v3（site key 形如 `6Lc...`，v3 是隐形的，前端 execute 后才拿 token）。
  - API：`POST /api/login`，JSON，body 只认 `email` + `password`。
- 关键差异：**CAPTCHA 校验只挂在 Web 表单侧，API 侧没有**。

## 2. 前置条件

- 能访问 `<HOST>` 的 `/api/login`（部分部署会把该路径放进 CDN 白名单，其他路径可能被边缘设备挡）。
- 全程 `curl --noproxy '*'`：本机配了代理时，代理会返回自己的错误页，制造假 400/403。
- 必须带 `Accept: application/json`，否则 Laravel 可能走 HTML 分支返回 302。

## 3. 复现步骤

### 3.1 判定 CAPTCHA 不是必填项

```bash
curl -sS --noproxy '*' -i -X POST "https://<HOST>/api/login" \
  -H 'Content-Type: application/json' \
  -H 'Accept: application/json' \
  -d '{}'
```

实测回显：

```
HTTP 400, content-type: application/json, 109B
{"status":false,"error_message":{"email":["Este campo es requerido"],"password":["Este campo es requerido"]}}
```

判读：validator 的错误清单里**只有 email 和 password**，没有 `recaptcha_token`，说明该端点不接受也不校验 CAPTCHA 字段。

### 3.2 判定凭据真的进入认证校验

```bash
curl -sS --noproxy '*' -i -X POST "https://<HOST>/api/login" \
  -H 'Content-Type: application/json' \
  -H 'Accept: application/json' \
  -d '{"email":"zz@example.com","password":"zz_invalid"}'
```

实测回显：

```
HTTP 401, 41B
X-RateLimit-Limit: 5
X-RateLimit-Remaining: 4
{"status":false,"message":"Unauthorized"}
```

判读：401（而不是 400/422）说明请求已通过全部前置校验、真正执行了密码比对；同时响应头暴露出节流桶。

### 3.3 判定节流桶的维度（核心）

对同一 email 串行重复 3.2 六次，实测：

| 次数 | 状态码 | X-RateLimit-Remaining |
|------|--------|----------------------|
| 1 | 401 | 4 |
| 2 | 401 | 3 |
| 3 | 401 | 2 |
| 4 | 401 | 1 |
| 5 | 401 | 0 |
| 6 | **500**（16B `{"status":false}`） | Limit 变 `1000`，Remaining `986` |

再分别用 5 个不同 email 各发一次：

```
每次均 HTTP 401，X-RateLimit-Remaining 都回到 4
```

判读：桶以 **email 为 key** 独立计数，不存在 IP 桶或全局桶。超限时 Laravel 的 `ThrottleRequestsException` 被应用映射成 HTTP 500，且**不返回 429 / Retry-After / 账号锁定提示**。

## 4. 结论与影响面

- 匿名可用的密码校验通道：无 CAPTCHA、无设备指纹、无全局节流。
- 单邮箱 `5 次/窗口`（窗口长度未测定），跨邮箱可无限重试 → 适合「少量常见口令 × 大量邮箱」的密码喷洒/凭据填充。
- 全程对不存在与存在的邮箱都返回同一 `401 {"status":false,"message":"Unauthorized"}`，**没有账号枚举差异**（本文仅作基线观察，未单独系统化验证枚举维度）。
- 定向爆破单账号时要注意 5 次/窗口的硬上限，第 6 次返回 500 不代表接口挂了。

## 5. 失败 / 误判的常见原因

1. 少了 `Accept: application/json` → 返回 HTML 302 回 `/admin/login`，误以为被拦。
2. 走了本机代理 → 拿到代理错误页，假 400/403/200。
3. 没有先跑基线 401 就看限流 → 把 CDN 拒绝（403/503）当成节流响应。
4. 拿 `POST /api/login` 的结论去推 `/admin/login`：Web 表单侧是**真的有** reCAPTCHA v3，且 token 参与服务端校验，两套链路不能混用。
5. 第 6 次 500 → 换个 email 立刻 401 复现，即可确认是节流映射而非服务异常。

## 6. 修复建议

- API 侧同样做服务端 reCAPTCHA/风控校验（或要求一次性签名），不要只在 Web 表单放 site key。
- 节流键至少叠加 `IP + 账号`，并增加全局桶；超限返回标准 `429` + `Retry-After`。
- 统一认证失败响应，避免 500 泄露「已进入节流」这一状态。