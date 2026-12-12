# 后台 login-config 零鉴权：MFA 策略 + Turnstile 公钥 + 鉴权断层证明

## 0. 适用面

- 运营后台为 umi（或同类）SPA，前端 chunk 名形如 `p__User__Login__index.<hash>.async.js`
- 管理 API 统一前缀 `/api/admin/*`，绝大多数端点返回 401
- 存在「登录前」类接口：`login-config` / `login` / `refresh` / `captcha` / `public*`

## 1. 复现

```bash
H=admin.<平台域>; IP=<源站IP>
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'

curl -k -s --noproxy '*' --resolve $H:443:$IP -A "$UA" \
  -D lc.h -o lc.b -w '%{http_code}|%{size_download}|%{content_type}\n' \
  --max-time 20 "https://$H/api/admin/login-config"
cat lc.b
```

实测回显（零 Cookie / 零 Authorization / 零 token）：

```
HTTP/2 200
content-type: application/json; charset=utf-8
content-length: 135

{"success":true,"data":{"mfaReady":true,"mfaRequired":true,"ready":true,"required":true,
 "turnstileSiteKey":"0x4AAAAAADqfq0sGkATO_JG7"}}
```

### 必做阴性基线（排除 SPA 兜底假阳性）

```bash
curl -k -s --noproxy '*' --resolve $H:443:$IP -D - -o /dev/null \
  "https://$H/zz-notexist-<rand>.html?x=1"
# → 200 / 472B / text/html; charset=utf-8 / etag: "dmsd83sa2ku8d4"
```

两者对比：`application/json` + 135B vs `text/html` + 472B + 固定 etag ⇒ 前者是真实业务响应，不是 umi 兜底页。

### 发现路径

从 `https://<admin>/p__User__Login__index.<hash>.async.js`（200 / 12688B，chunk 尾部无 sourceMappingURL）中 grep 出唯一接口串 `/api/admin/login` 与 turnstile / mfa 相关标识，再对该「登录前配置」接口发一发 GET。

## 2. 判据

1. 零凭据返回 200 + `application/json`；
2. 响应体含 `mfaRequired` / `mfaReady` / `ready` / `required` 与 `turnstileSiteKey`；
3. 体积/etag/content-type 与随机路径的 SPA 兜底页明显不同。

## 3. 影响（如实定级 low）

- **不是密钥泄漏**：Turnstile `siteKey` 是前端公钥，设计上可公开；`mfaRequired=true` 本身是正确配置。
- **真正价值是情报确定性**：验证者据此知道登录必须同时过「口令 + Turnstile + TOTP」三关，不必再猜；也据此判断 TOTP 无法走私钥，避免浪费口令验证配额。
- **攻击面提示**：证明 `/api/admin/*` 不是全局中间件覆盖，存在匿名可达路由 ⇒ 可继续以 `login` / `refresh` / `captcha` / `public` / `health` 前缀枚举其它断层。

## 4. 失败常见原因

| 现象 | 原因 |
|---|---|
| 200 + 472B + text/html | 该路由不存在，落到 SPA 兜底；不要把兜底当"零鉴权返回" |
| 401 | 该部署已给 login-config 挂鉴权，本条不成立 |
| 000 / TLS EOF | 走了代理；改 `--noproxy '*'` + `--resolve` 直连 |
| 200 但 JSON 里没有 mfa 字段 | 版本不同，字段可能改名；以「零凭据拿到真实 JSON」为唯一判据 |

## 5. 相邻条目

- kb#27798：同后台 `admin.<平台域>` 的前端 chunk 全量零鉴权暴露（静态面）；本条是**动态面**的一个匿名路由，互不覆盖。