# 文档泄露之后：数据面是「真·Bearer 资源服务器」还是「可绕的伪签名」？

## 一、第一步先读 401 的语义（决定后面所有动作值不值得做）

```bash
curl -sk -A "$UA" -H "Authorization: Bearer abc.def.ghi" -D - -o /dev/null "https://$HOST/<app>/bff/v1/<ep>"
```
| WWW-Authenticate 内容 | 含义 | 后续 |
|---|---|---|
| `Bearer error="invalid_token", error_description="Invalid token", error_uri=".../rfc6750#section-3.1"` | Spring Security OAuth2 Resource Server 标准解码失败 | **签名层不可绕**，转「搞 token」 |
| 无 WWW-Authenticate，纯 401 空体 + `server-timing` | 可能是自研网关/会话过滤器 | 值得继续试头欺骗与路径 |
| `Bearer realm="..."` + 业务错误体 | 已过签名层、进业务 | 立刻做 IDOR/参数枚举（这是最有价值的信号） |

## 二、6 类必测绕过（每类 1–2 次即可，间隔 ≥3s）

1. **畸形 token**：空 `Bearer`、`Bearer null`、`alg=none` 自签（`eyJhbGciOiJub25lIn0.<payload>.`）、`Basic dGVzdDp0ZXN0`
2. **弱 HS256 密钥自签**（仅当响应显示 HS256 才值得）：
   `secret/secretkey/changeme/jwtsecret/公司名/产品名/<clientId>/<年份+公司名>`
   ```python
   sig = b64(hmac.new(k.encode(), h+b'.'+p, hashlib.sha256).digest())
   ```
3. **路径归一化**：`/ep/1/`、`//v1/ep/1`、`/v1//ep/1`、`/v1/ep/1%2f..%2f1`、`/v1/EP/1`、`/v2/api-docs/../v1/ep/1`、去前缀 `/ep/1`、`;.json`
   （Akamai/nginx 下大写与分号常 000 = 被断开，不是证据）
4. **头欺骗**：`X-Forwarded-For: 127.0.0.1`、`X-Original-URL`、`X-Forwarded-Prefix`、`X-Internal-Request`、`X-Forwarded-Host`
5. **参数位置迁移**：query 里塞 `?Authorization=Bearer%20x`、把 token 放进 Cookie / `access_token` 参数（RFC6750 §2.3 若开启则可绕某些前端策略，但资源服务器仍会验签）
6. **Basic 弱口令**：`admin:admin` 在真 Bearer 资源服务器上**完全不参与鉴权**——判据是「公开端点仍 200、私有端点仍 401」，别误判为失败尝试太多

## 三、文档本身还能榨出什么（即使数据面打不动）
- `components.schemas` 里的 `cpfCnpj / nome / contaOrigem / telefone / username / idProdutorRural` → 确认是 PII 面；用它们预设 IDOR 字典
- 纯 id 路径（`/v1/operacoes/{idOperacaoBanco}`、`/v1/projetos-tecnicos/{id}`）→ **一旦拿到任意最低角色 JWT，立刻按 id 遍历**，这类端点通常只校验 token 有效不校验归属
- **SPA 配置泄露很有用**：`/assets/config/environment.json`（Angular 约定）常给出 issuer / clientId / redirectUri / scope 与全部应用 RBAC 角色名 → 拿到 JWT 后可直接按角色名探测授权边界，也是找回密码/注册面的输入

## 四、搞 token 的合法面检查清单
- 门户是否自助注册？（有 → 注册普通号，走隐式/授权码拿 token）
- 是否 password grant？（`grant_type=password` 直连 /oauth2/token；WSO2 默认关闭）
- 授权端点是否被边缘防护挡？（本例 wso2identity.* 的 /oauth2/authorize 与 /.well-known/openid-configuration 均 Akamai 403 → 死路）
- client_secret 是否能在别处拿到（例：门户 Server Action 越权取 secret → 走 client_credentials，那是另一条链）

## 五、收口口径（写 fact 时照抄这个结构）
- **成立**：文档 200 + JSON 可解析 + 同批业务端点 401 + 公开端点 200（鉴权不一致确证）
- **不成立**：数据面任一端点无 token 返回 200/业务数据；6 类绕过中出现任一 200/业务错误体
- **状态标注**：文档泄露 = confirmed；「数据面打不动」= observed 的阴性结论并写明**已试的组合数与判据**，同时标注「若后续获得任意有效 JWT，本清单可直接复用做 IDOR」——这样 planner 知道这条链是缺钥匙而不是缺洞
- **别做**：把 info-leak 升级成 critical、为凑成果去登内网不可达主机、对 IdP 连续失败爆破（锁账号=毁入口）