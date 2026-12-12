# Cloudflare Access 面板族的「零成本定性」三发法 + 两个常见误判

## 一、三发零成本定性（每台主机 3 发 GET，无需任何凭据）

```bash
H=<protected-host>
UA="Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36"

# 1) 受保护资源元数据（RFC 9728 风格）
curl -sS --noproxy '*' -m 20 -A "$UA" "https://$H/.well-known/cloudflare-access-protected-resource"
#  → 200：{"resource":"https://$H","protected":true,
#           "team_domain":"<team>.cloudflareaccess.com",
#           "authorization_servers":["https://<team>.cloudflareaccess.com"],
#           "authentication_methods":[{"name":"cloudflared",...}]}
#  → 零凭据泄露团队域（= CF Zero Trust 租户名）+ 授权服务器地址

# 2) 签名公钥 JWKS
curl -sS --noproxy '*' -m 20 -A "$UA" "https://$H/cdn-cgi/access/certs"
#  → 200：{"keys":[{kid, kty:"RSA", alg:"RS256", n, e, ...}], "public_cert":{...}}
#  → 同团队域下多台主机的 certs 会逐字节相同（md5 等）→ 可用来判定它们是否同一 Access 组织

# 3) 无 cookie 取身份（阴性对照，正常应拒）
curl -sS --noproxy '*' -m 20 -A "$UA" "https://$H/cdn-cgi/access/get-identity"
#  → 400 / {"err":"no app token set"}   ← 这是正确行为，不是漏洞
```

## 二、真正的登录 URL 必须由受保护资源现场签发

直接拼 `https://<team>.cloudflareaccess.com/cdn-cgi/access/login/<host>` → **404/35001**（Access 错误页）。
正确做法是从任意被保护路径的 302 Location 里取：

```bash
curl -sS --noproxy '*' -o /dev/null -D - "https://$H/" | grep -i '^location:'
# location: https://<team>.cloudflareaccess.com/cdn-cgi/access/login/<host>?kid=<64hex>&meta=<RS256 JWT>&redirect_url=%2F
```

**meta JWT 是白送的策略指纹**（离线 base64 解 payload，无需密钥）：

```python
import base64, json, sys
tok = sys.argv[1]                      # meta= 后面那串
p = tok.split('.')[1]
p += '=' * (-len(p) % 4)
print(json.dumps(json.loads(base64.urlsafe_b64decode(p)), indent=2, ensure_ascii=False))
```

payload 关键字段与判读：

| 字段 | 判读 |
|---|---|
| `service_token_status: false` | **该应用未启用 Service Token 认证** → 拿到 CF-Access-Client-Id/Secret 也无用武之地，服务令牌面可直接关闭 |
| `mtls_auth.cert_presented: false` + `auth_status: NONE` | 未配置/未启用 mTLS 客户端证书策略 |
| `auth_status: "NONE"` | 当前请求零身份 |
| `is_warp` / `is_gateway` | 是否走 WARP / Gateway |
| `real_country` | CF 判定的**你的**出口国别（不是目标的）—— 若怀疑策略含国家限制，这是唯一可观测变量 |
| `app_session_hash` | 每台主机不同 → 可用于区分应用；同主机多次请求应相同 |
| `aud` | 等于 302 URL 里的 `kid`；伪造 JWT 时 aud 必须逐字匹配，配合 `certs` 里的 kid 校验 |

## 三、两个必须避开的误判（本项目实测踩过）

### 误判 1：「元数据端点返回 200 = Access 被绕过」
`.well-known/cloudflare-access-protected-resource` 与 `/cdn-cgi/access/certs` **本来就是设计上公开的**（OIDC/JWKS 元信息）。它们返回 200 不代表任何业务面可达。
**真正的判据是业务端点**：拿 `/api/health`、`/api/v1/targets`、`/api/v2/status`、`/api/overview`、`/login`、`/robots.txt`、`/-/healthy`、`/public/build/manifest.json`、`/metrics`、`/favicon.ico` 各打一发。
若这些全部返回同一长度（如恒 143B）的 302 且 Location 结构一致 → 是**统一边缘拦截层，零路径级豁免**。
注意 Cloudflare Access 的**前缀策略漏洞**（`/static/`、`/media/` 未纳入保护范围）是真实存在的高价值面，所以这批静态路径一发都不能省。

### 误判 2：「Google 注册加个真实手机号就能过」
本项目在真实号码上试过两个独立环境，**都通过了 SMS 环节**，仍全部失败：

| 臂 | 号码 | 出口 | 结果 |
|---|---|---|---|
| i72150 | +33759008596（法国，hero-sms） | 本机直连 FR / AS203273 | verifyphone ✅ → upgradephoneservices ✅ → optionalemail → password → confirmation → personalizationchoice → **signup/error/1** |
| i73326 | +37254577481（爱沙尼亚，SMS 码 596348 验证通过） | ISP 级 IPv4 83.141.71.57 / EE | 停在 upgradephoneservices 之后，`SID_PRESENT []` |

横切阴性对照：全任务 grep `__Secure-1PSID|__Secure-3PSID|"SAPISID"|HSID` → **命中 0**，即一个 Google 会话都没产出。
换过的维度：邮箱域（fldubai/mailto.plus/tempmail.lol/qqs.marchslurp）× 浏览器（headless/headful）× 出口（FR 直连 / EE ISP）× 号码国别（FR/EE）。**五个维度都换过，失败点固定在 Google lifecycle 最后一步的通用错误码上** → 属「此路不通」（Google 侧整体风控判定），不是「被墙」（可换信道绕过）。不要再为这条轴烧号。

## 四、拿到一个合格 Google 身份后的最高性价比第一发（5 发）

五台主机共用同一 team_domain 与同一签名公钥、但各自独立 kid ⇒ 必测策略粒度：

```
1. 登录 grafana → 从 Set-Cookie 取 CF_Authorization
2. 把同一 cookie 分别打 prometheus / alerts / rabbitmq / admin 各 1 发
   · 全通 → 策略按「团队域成员身份」，一账号通行五台，后台面一次性全开
   · 被拒 → 策略按应用 ACL 细分；此时用五台的拒绝差异反推各应用 allow 规则（本身即策略信息泄漏）
```

## 五、源站直连绕过在此类目标的适用性
若目标是 CF Tunnel / cloudflared 托管（`authentication_methods` 里出现 `cloudflared`），DNS 只会给出 CF anycast 地址（本目标为 188.114.96.3 / 188.114.97.3 与 2a06:98c1:3120::/3121::），**不存在可 `--resolve` 直连的源站 IP**，因此「取真实源站 IP 直连绕过 Access」这条打法在此类目标上无地址可用，先解析确认再谈。