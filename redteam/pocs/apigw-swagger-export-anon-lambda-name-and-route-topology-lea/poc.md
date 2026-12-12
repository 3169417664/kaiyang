# 开放桶内 API Gateway swagger 导出件：匿名读内部 Lambda 函数名与网关路由结构

## 一、一句话结论

桶内 `platform-generic-api-gw-config-export/prod-PlatformGenericRestApiGw-v1-swagger-apigateway.json`
对**零凭据匿名调用者**返回 `200 / 12652B / application/json`，明文给出 API Gateway 的完整路由表与**后端集成目标（内部 Lambda 函数名）**：

| path | methods | integration |
|---|---|---|
| `/gamerji-assist` | options | — |
| `/gamerji-assist/{proxy+}` | options + any-method | `PlatformFaasBashArenaHandler/invocations` |
| `/kgen-corp-cms` | options | — |
| `/kgen-corp-cms/{proxy+}` | options + any-method | `PlatformFaasKGenCorporateSiteCMS/invocations` |
| `/progress-validator/{proxy+}` | any-method | `PlatformFaasProgressValidator/invocations` |
| `/px-tracker-evt-drop` | get, options | （无 integration 段） |

`definitions` 仅 `['Empty']`（唯一模型是空对象，零字段定义）；**无 `securityDefinitions`、无 apiKey 值、无 Authorizer 定义**。

属于「内部基础设施命名约定 + 网关代理拓扑」泄露，不含凭据/业务数据/CRM 路由。

## 二、前置条件

1. 目标桶以**自定义域名**对外（形如 `<env>-<purpose>-bucket.<主域>`），或已知 `s3.<region>.amazonaws.com` 端点。
2. 桶未开 Block Public Access / 桶策略允许匿名 `s3:GetObject`（只读）。
3. 无需任何 Cookie / Authorization / AK-SK。
4. **必须 `curl --noproxy '*'` 直连**（本机/平台代理会把 200 变成 403/502/000，最高频假阴性）。
5. 只需普通浏览器 UA。

## 三、复现步骤

```bash
B=https://pre-prod-admin-bucket.kgen.io
K=platform-generic-api-gw-config-export/prod-PlatformGenericRestApiGw-v1-swagger-apigateway.json
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'

# 0) 面确认：对象零凭据可读（同时拿到字节数与类型）
curl -sS -D - --noproxy '*' -m 25 -A "$UA" "$B/$K" -o gw_prod.json -w '\n%{http_code} %{size_download} %{content_type}\n'
#   命中：HTTP/2 200 / content-length: 12652 / content-type: application/json
#   未命中：403 <Code>AccessDenied</Code>（桶策略收紧）/ 404 NoSuchKey（对象被删）

# 1) 解析路由表与集成目标（不要只看状态码）
python3 - <<'EOF'
import json
d = json.load(open('gw_prod.json'))
print('swagger', d.get('swagger'), '| title', d.get('info', {}).get('title'))
print('host', d.get('host'))
for p, ops in d.get('paths', {}).items():
    for m, spec in ops.items():
        integ = (spec.get('x-amazon-apigateway-integration') or {})
        print(f'{m:42s} {p:34s} -> {integ.get("uri","")}')
print('definitions', list(d.get('definitions', {}).keys()))
print('securityDefinitions', d.get('securityDefinitions'))   # 期望 None
EOF

# 2) 目录视图确认同前缀下还有 stage 版本（可选，佐证导出机制不是单点残留）
curl -sS --noproxy '*' -A "$UA" "$B/?list-type=2&delimiter=/&prefix=platform-generic-api-gw-config-export/&max-keys=100"
```

### 本次实际解析输出（逐字）
```
swagger 2.0 | title prod-PlatformGenericRestApiGw
paths = 6 条：
  options     /gamerji-assist
  options     /gamerji-assist/{proxy+}
  any         /gamerji-assist/{proxy+}      -> arn:aws:apigateway:<region>:lambda:path/.../PlatformFaasBashArenaHandler/invocations
  options     /kgen-corp-cms
  options     /kgen-corp-cms/{proxy+}
  any         /kgen-corp-cms/{proxy+}       -> .../PlatformFaasKGenCorporateSiteCMS/invocations
  any         /progress-validator/{proxy+}  -> .../PlatformFaasProgressValidator/invocations
  get,options /px-tracker-evt-drop          （无 integration 段）
definitions = ['Empty']
securityDefinitions = None
```

## 四、判据表

| 观测 | 结论 |
|---|---|
| `200` + `application/json` + `swagger:"2.0"` + `paths` 非空 | 匿名可读的 API Gateway 导出件（主判据） |
| `x-amazon-apigateway-integration.uri` 含 `lambda:path/.../<FunctionName>/invocations` | 内部 Lambda 函数命名泄露 |
| `{proxy+}` + `x-amazon-apigateway-any-method` | 网关代理通配形态泄露（可推断任意子路径转发） |
| `definitions == ['Empty']` 且无 `securityDefinitions` | 内容仅拓扑，无凭据/模型（定级上限 low） |
| `200` 但正文是 HTML/SPA 首页 | 反代回落，**假阳性**，放弃 |
| `403 AccessDenied` | 桶策略已收紧（本条失效） |

## 五、影响边界（必须如实写，别超卖）

- **已证实**：内部 Lambda 命名约定（`PlatformFaas*Handler`）、4 条 API Gateway 前缀与 `{proxy+}` 代理形态、埋点入口 `/px-tracker-evt-drop` 存在性、内部网关 host 名。
- **未取得**：任何凭据 / API Key / Authorizer 定义 / 业务数据 / 券码 / 卡号 / 订单 / 会话。
- **该 swagger 与承载业务的 CRM 后端无关**：CRM 是独立的 Go 服务（响应形如 19B 原生 `404 page not found`、JSON `errCode=BAD_REQUEST|UNAUTHORIZED`，内部包名 `platformExlr8`），其路由完全不在此 swagger 中 ⇒ **不能用它反查 CRM 的 categories / landing-pages / orders / vouchers 接口**。
- 无 `securityDefinitions` 与 apiKey 值 ⇒ 不能直接用于调用受保护接口。

## 六、证伪条件

1. 该 URL 返回 `403`/`404`（桶策略收紧或对象删除）→ 本条不成立。
2. `paths` 出现含 `voucher` / `order` / `crm` / `exlr8` 的路径，或 `definitions` 出现非 `Empty` 的模型 → 影响面升级，需重新定级。
3. 出现可用的 `apiKey` / `securityDefinitions` 值 → 从信息泄露升级为凭据泄露。

## 七、失败时的常见原因

1. **403 / 502 / 000** → 没绕代理；检查 `--noproxy '*'` 与 `HTTP(S)_PROXY` 环境变量。
2. **404 NoSuchKey** → 对象名/前缀拼错（该前缀下 prod 与 stage 各一份，注意 `prod-` / `stage-` 前缀）。
3. **200 但 HTML** → 桶自定义域名被反代到站点 SPA，不是真 S3；先做 `GET /?list-type=2&max-keys=2` 判 `<ListBucketResult>`。
4. **能列不能读 / 能读不能列** → 两层是独立配置；只有 GetObject 时用已知 Key 直取。
5. **把 swagger 里的 host 直接当业务入口打** → 该 host 是内部网关域名，DNS 未必公网可解析。

## 八、关联条目

本对象是同一开放桶（匿名 ListBucket + GetObject，12000+ 对象 / ~741GB，含用户手机号·钱包 CSV）内的一个高信息密度文件；桶本身的结论见 kb `s3-custom-domain-bucket-anon-list-getobject-pii-swagger-expo`（id 1007）。本条只固化「swagger → Lambda 名/拓扑」这一增量，避免下次重复解析。

## 九、修复建议

1. 配置导出件不入业务桶；如必须留存，放私有前缀并只允许 CI principal 读。
2. 桶级启用 S3 Block Public Access 四项全开，桶 ACL private。
3. 对外分发只对具体前缀放开 `s3:GetObject`，**绝不放 ListBucket**。
4. 内部函数命名/网关 host 不出现在可匿名读取的对象中。