# ASP.NET Core ProblemDetails 模型绑定失败 → 内部控制器/Body 类型全名泄露

> 与 kb#750（.NET Core 数组体吐完整 DTO 类名，目标 Zd.Comprehensive）同属「数组体打绑定层」原语，**差异**：
> 本条走的是 **框架默认 ProblemDetails 400 包装的 `errors.$`**（不是业务层把异常塞进 message），
> 因此额外泄露 **控制器类名 + 嵌套 Body 类型名**（`Controller+BodyType`），可直接得到 action→controller 归属映射；
> 另附 405/200 vs 401+固定短 body 的「门内/门外」指纹判据。手法可互相套用，目标不同不冲突。

## 前置条件
- 目标为 ASP.NET Core WebAPI，请求体走 System.Text.Json 反序列化。
- 目标未把模型绑定异常收敛成统一脱敏错误体（未自定义 `InvalidModelStateResponseFactory`、
  未设 `ApiBehaviorOptions.SuppressModelStateInvalidFilter`）。
- 零凭据：不需要账号、Cookie、X-Api-Key 或任何前置配置；仅需能以 `application/json` 发 POST。
- 执行侧建议 `curl --noproxy '*'` / `requests(trust_env=False)`，避免代理出口造成 TLS 改写或代理错误页假象。

## 1) 主判据：根类型不匹配的数组体

```
POST /api/market/lead HTTP/2
Host: <target>
Content-Type: application/json

[]
```

```
HTTP/2 400
content-type: application/json; charset=utf-8

{"type":"https://tools.ietf.org/html/rfc9110#section-15.5.1",
 "title":"One or more validation errors occurred.","status":400,
 "errors":{"$":["The JSON value could not be converted to PS5WebKit.Controllers.PaMarketController+LeadBody. Path: $ | LineNumber: 0 | BytePositionInLine: 1."]},
 "traceId":"00-..."}
```

命中：`errors.$` 里出现 `<命名空间>.<控制器类名>+<嵌套 Body 类型名>` 字面量。

## 2) 同控制器第二端点复现（证明是机制，不是单点）

```
POST /api/i18n/prefs   Content-Type: application/json   body: []
→ HTTP/2 400
  errors.$ = "The JSON value could not be converted to PS5WebKit.Controllers.PaMarketController+PrefsBody. Path: $ | LineNumber: 0 | BytePositionInLine: 1."
```

两个语义完全不同的路由（market/lead 与 i18n/prefs）落回**同一个控制器类名** —— 说明路由前缀与控制器类名无必然对应，
拿到类名即可反推「哪些 action 归属同一个控制器」，为后续请求体构造和权限面梳理省掉大量盲试。

## 3) 字段级 oracle（粒度更细，逐字段确认真实期望类型）

```
POST /api/market/lead   Content-Type: application/json

{"contact":["a@b.com"],"message":"hi"}

→ HTTP/2 400
  errors.$.contact = "The JSON value could not be converted to System.String. Path: $.contact | LineNumber: 0 | BytePositionInLine: 13."
```

- 报 `System.String` / `System.Int32` / `System.Decimal` 等 → 该字段**存在**，且类型已知。
- 静默通过（不改错误形态）→ 字段被 DTO 忽略（不存在）。ASP.NET Core 默认忽略未知字段，
  所以字段存在性 oracle **必须用「类型错配」而不是「缺字段」**。

## 4) 阴性对照（必做，否则会把「所有请求都泄露」当结论）

```
POST /api/market/lead   Content-Type: application/json

{"contact":"a@b.com","message":"hi"}

→ HTTP/2 200 · 82B · {"ok":true,"id":"<ID>","cc":"CA","at":"<ISO8601 UTC>"}
```

合法请求 body **不含任何类型名**。结论：泄露只在标记为 invalid 的绑定失败分支触发，正常请求不泄露 ——
这也是危害止于 low 的直接依据（同时说明该端点本身处于免鉴权放行侧）。

## 5) 副产品：门内/门外指纹原语

拿到控制器归属后，对同控制器下其它 action 发写方法观察门形态：

| 观测 | 解读 |
|---|---|
| 405 Method Not Allowed | 路由存在但方法不匹配，**未被鉴权中间件覆盖**（放行侧，值得继续构造 body） |
| 200 / 400 业务响应 | 同上，在鉴权门之外 |
| 401 + 固定长度短 body（本例 102B `DENIED`） | 在 X-Api-Key 门内，需密钥，短线不再投入 |

实测 `POST /api/market/context` → 405（而非 401+102B），据此把「405/200 = 门外、401+固定短 body = 门内」
当作稳定指纹原语使用。**注意：这只是门形态判据，不等于已突破。**

## 判据汇总
- **成立**：HTTP 400 + ProblemDetails（或等价错误体）的 `errors` 中出现 `<Namespace>.<Controller>+<BodyType>` 字面量。
- **证伪**：返回 400 但 errors 内无内部类型字面量；返回统一脱敏错误；全部 401。

## 失败常见原因
1. 目标自定义了 `InvalidModelStateResponseFactory` 或关闭了模型验证过滤器 → 400 被改写成泛化文案，本原语失效。
2. 目标用 Newtonsoft.Json 而非 System.Text.Json → 报错文案不同（形如 `Cannot deserialize the current JSON array (e.g. [1,2,3]) into type '<类型全名>'`），
   仍是同一类泄漏，只是判据字符串要换；此时同样能拿到类型名。
3. 前置 CDN/WAF 把裸 `[]` 直接挡成 403 → 先跑正常请求确认端点可达，再判断是拦截还是本就无此路由。
4. 端点不存在时 ASP.NET Core 常见 404，或前端 SPA fallback 回 200 HTML —— 不要把 HTML 页当命中。
5. 走代理导致 000 / TLS EOF / 代理错误页 → 加 `--noproxy '*'` 或 `trust_env=False` 复测。

## 复现要点（可复用到其它 ASP.NET Core 目标）
1. 先列匿名可达 POST 端点（前端 bundle 里的 `/api/*`、表单、健康探针、i18n/prefs、lead/contact、feedback 等）。
2. 每个端点发 `[]`（根类型不匹配），一律看 `errors` 里的类型字面量。
3. 用「真实字段 + 数组值」做字段级类型探测，把请求体契约拼完整。
4. 用 405/200 vs 401+固定短 body 切分放行侧与门内侧，把预算集中在放行侧。
5. 判据始终配阴性对照，避免把 WAF/CDN 行为误读成信息泄露。