# Laravel CSRF `$except` 含 `api/*`：线上验证与定级方法

## 一、为什么必须实测，不能只靠代码审计

`VerifyCsrfToken::$except = ['callback/*','api/*']` 在源码里一目了然，但：

1. 线上路由可能由**闭源插件动态加载**（`ShopServiceProvider::boot()` 里的
   `file_exists()` + `loadRoutesFrom()`），本地中间件栈与线上不等价，代码结论
   不能直接外推为线上行为。
2. 豁免的**危害等级**完全取决于 Cookie 的 `SameSite` 属性，与代码无关。

## 二、Step 1：基线差分（证明 CSRF 中间件真实生效）

挑 2~3 个确定挂 `VerifyCsrfToken` 的路由（`web`/`shop`/`admin` 组），零 token 打：

```bash
curl -s -o /dev/null -w "%{http_code}\n" -X POST "https://target/forgotten/send_code" \
  -H "locale: en" --data "email=a@b.com"
curl -s -o /dev/null -w "%{http_code}\n" -X POST "https://target/login" \
  -H "locale: en" --data "email=a@b.com&password=x"
```

期望 **419**。若返回 200/422，说明中间件在该路由没生效，419 另有来源，整条结论作废。

## 三、Step 2：豁免验证（零 token + 跨站打 /api/*）

关键是**同时**去掉 token 并加上跨站 `Origin`/`Referer`：

```bash
curl -s -w "\n[%{http_code}]\n" -X POST "https://target/api/carts" \
  -H "locale: en" -H "Content-Type: application/json" \
  -H "Origin: http://127.0.0.1:9999" -H "Referer: http://127.0.0.1:9999/p.html" \
  -d '{"sku_id":15500,"quantity":1}'
```

- 返回 419 / `CSRF token mismatch` ⇒ 未豁免，收手。
- 返回 200 + 业务 JSON ⇒ **豁免成立且不校验 Origin/Referer**（这是比"只不校验 token"
  更严重的一层，XHR 型攻击不再有门槛）。

再换 `Origin: https://evil.example` 复测一次，确认不是白名单放行某个值。

### 批量确认豁免覆盖面

把 `/api/*` 下所有已知写端点零 token 打一遍，记录返回码。
返回 422（参数校验）/ 500（模型不存在）都算**进入业务层**，只有 419 才是被 CSRF 拦。

## 四、Step 3：SameSite 定级（决定 medium 还是 high）

```bash
curl -s -D - -o /dev/null "https://target/login" -H "locale: en" | grep -i "^set-cookie"
```

对照表：

| `hc_*_session` 的 SameSite | 跨站 POST 是否带 Cookie | 危害 |
|---|---|---|
| 无 / `None` | 带 | **high**：任意第三方页面即可代受害者写操作 |
| `Lax`（默认） | **不带** | 需继续查两条缺口（见下），否则仅影响攻击者自身会话 |
| `Strict` | 不带 | 同 Lax，且连顶层导航都不带 |

### Lax 下的唯二缺口（必须都排查）

**缺口 A：顶层 GET 上有没有写操作**

```bash
for u in /api/carts /api/checkout /api/orders/1/pay /api/orders/1/confirm /api/me; do
  curl -s -o /dev/null -w "GET $u -> %{http_code}  " "https://target$u" -H "locale: en"
  curl -s -i -X OPTIONS "https://target$u" -H "locale: en" | grep -i "^allow:"
done
```

`Allow: GET,HEAD,PUT,DELETE` 且 GET 返回 404 时，说明该资源不支持 GET
（404 是「方法不匹配」而非「资源不存在」——注意区分 nginx 404 与 Laravel
方法不允许）。若真有 GET 型写操作，Lax 立即失效，按 high 处理。

**`_method` / `X-HTTP-Method-Override` 不是绕过**：它把 PUT 伪造成 POST，
方法仍是 POST，跨站依旧受 Lax 约束。别把它当漏洞。

**缺口 B：同站（same-site）HTML 投放面**

`SameSite=Lax` 只拦跨 **site**。`a.target.com` 与 `b.target.com` 同属
`target.com`，是 **same-site**，Cookie 会带上。所以只要能往任意
`*.target.com` 上落一个 HTML，Lax 就被绕过。逐一排查：

```bash
# 1. 匿名上传面：能否落 .html/.svg，白名单是什么
curl -s -X POST "https://target/files" -H "X-CSRF-TOKEN: <meta token>" \
  -F "file=@poc.html;type=text/html" -F "_token=<meta token>"
# 期望被拒：422 "The file must be a file of type: jpg, png, ..."

# 2. 对象存储桶：既有对象里有没有 svg/html/js，且是否可匿名写
curl -s "https://storage.target.com/bucket/?list-type=2&max-keys=1000" | grep -o '<Key>[^<]*</Key>'
curl -s -o /dev/null -w "%{http_code}\n" -X PUT "https://storage.target.com/bucket/x.html" \
  -H "Content-Type: text/html" --data "<script>alert(1)</script>"
# 403 AuthorizationQueryParametersError => 需 SigV4，不可写

# 3. 静态目录穿越
curl -s -o /dev/null -w "%{http_code}\n" "https://target/plugin-static/../composer.json"
curl -s -o /dev/null -w "%{http_code}\n" "https://target/plugin-static/%2e%2e/%2e%2e/composer.json"

# 4. 反射型 HTML 注入（搜索页/错误页）
curl -s "https://target/search?keyword=<b>zzq1</b>" | grep -c "zzq1"
```

四项全阴 ⇒ Lax 无法绕过，定级收敛到 **medium**（若同组还有缺鉴权则叠加
理由充分；否则可降 low，属 defense-in-depth 缺口）。

## 五、常见误判

| 误判 | 纠正 |
|---|---|
| 代码里有 `api/*` 就报 high | 必须线上实测 419 vs 200 差分 + 查 SameSite |
| `Access-Control-Allow-Origin: *` 就等于可跨站读数据 | 看有没有 `Access-Control-Allow-Credentials: true`；没有则浏览器只让读公开响应，带凭据请求的响应读不到 |
| `_method=PUT` 能降级成 GET 绕过 Lax | 方法仍是 POST，无效 |
| 预检 204 说明攻击可行 | preflight 通过 ≠ 带凭据；`ACAO: *` 与 `ACAC: true` 互斥 |
| 登录接口回 200 就是拿到会话 | 必须用 `/account`、`/api/me` 等判据验证会话是否**落地**；「登录成功但会话不落地」在改过 session driver / 多容器共享的部署上很常见 |

## 六、修复方向

1. `$except` 收敛为仅真实回调前缀（如 `['callback/*']`）。
2. 按具体路由白名单 + 显式 `Origin` 校验 + 一次性 nonce，替代通配符前缀豁免。
3. 会话 Cookie `SameSite=Strict`，并对 `/api/*` 引入双重提交 Cookie 校验。
4. 补 `Origin`/`Referer` 与 `Host` 一致性校验。