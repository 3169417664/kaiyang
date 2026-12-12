# HcApi /api/v1 数组型参数类型校验缺失 → 未捕获异常 500

## 一、前置条件

- 目标：B2B 批发/礼品卡平台 API，`b2b.<主域>`（同后端入口：生产 API 域名、源站 IP，三者行为一致）。
- 匿名即可：不需要任何 token / app_id / 签名 / Cookie。
- 全程直连，避免代理改写：`curl --noproxy '*'`；python 用 `requests` + `trust_env = False`。
- curl 打 `?token[]=1` 一律加 `-g`（或直接写 `%5B%5D`），否则 shell 会把 `[]` 当通配符吃掉。

## 二、复现步骤（含正控 / 负控，缺一条都不算数）

### 0) 基线：字符串型 token 走正常鉴权拒绝路径

```bash
H=https://b2b.<主域>
curl -sk --noproxy '*' -H 'Accept: application/json' \
  "$H/api/v1/categories?token=1" -w '\n%{http_code} %{size_download}\n'
```

期望：

```
HTTP 422 / 71B
{"status":"fail","message":"Token authorization is invalid","data":401}
```

关键：`?token=%5B%5D`（字面量 `[]` 当普通串）同样回 **422 / 71B**，说明服务端区分「字符串」与「数组」，500 不是 URL 解析问题。

### 1) 查询串侧：数组型 token

```bash
curl -sk --noproxy '*' -g -H 'Accept: application/json' \
  "$H/api/v1/categories?token%5B%5D=1" -w '\n%{http_code} %{size_download}\n'
```

期望：

```
HTTP 500 / 33B
{"message":"Server Error"}
```

不带 `Accept: application/json` 时返回 **6609B 的 HTML `<title>Server Error</title>` 页**（同一缺陷的表现随内容协商变化）。

### 2) body 侧：token 签发端点逐字段打类型门

固定四字段齐全，只把其中一个改成非标量：

```bash
curl -sk --noproxy '*' -X POST "$H/api/v1/token" \
  -H 'Content-Type: application/json' -H 'Accept: application/json' \
  --data-binary '{"app_id":"x","timestamp":1794257332,"nonce":"n","sign":[]}' \
  -w '\n%{http_code} %{size_download}\n'
```

期望 500 / 33B `{"message":"Server Error"}`。逐字段替换即可复现（见下表）。

### 3) 正控 / 负控：证明 500 不是路由缺失或统一拦截层

```bash
curl -sk --noproxy '*' -o /dev/null -w 'zzz=%{http_code}/%{size_download}\n' "$H/api/v1/zzz"   # 负控：nginx 404 / 548B
curl -sk --noproxy '*' -o /dev/null -w 'docs=%{http_code}/%{size_download}\n' "$H/api/v1/docs"  # 正控：200 / 27820B
```

## 三、复现矩阵（共 8 种变体，实测全部命中）

### A. GET /api/v1/categories（查询串）

| 参数写法 | 结果 |
|---|---|
| `?token=1` | 422 / 71B（基线，正常拒绝） |
| `?token=%5B%5D`（字面量串） | 422 / 71B（基线） |
| `?token[]=1` | **500 / 6609B HTML** |
| `?token[a]=1` | 500 / 6609B |
| `?token[x]=1` | 500 / 6609B |
| `?token[]=`（空值） | 500 / 6609B |
| `?token[0]=1&token[1]=2` | 500 / 6609B |
| `?token[token]=1` | 500 / 6609B |
| `?token[a][b]=1` | 500 / 6609B |
| 以上任意数组写法 + `Accept: application/json` | 500 / 33B `{"message":"Server Error"}` |

### B. POST /api/v1/token（JSON body，等价 curl 见 2)

```bash
post() { curl -sk --noproxy '*' -X POST "$H/api/v1/token" -H 'Content-Type: application/json' \
  -H 'Accept: application/json' --data-binary "$1" -w '  -> %{http_code}/%{size_download}\n'; }

post '{"app_id":"x","timestamp":1794257332,"nonce":"n","sign":[]}'
post '{"app_id":"x","timestamp":1794257332,"nonce":"n","sign":{}}'
post '{"app_id":"x","timestamp":[1],"nonce":"n","sign":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}'
post '{"app_id":"x","timestamp":1794257332,"nonce":["a"],"sign":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}'
post '{"app_id":["x"],"timestamp":1794257332,"nonce":"n","sign":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}'
```

五种全部 500 / 33B。`sign=[]` 复测 3 次，稳定 500 / 33B。

## 四、判据（三条同时成立）

1. 字符串基线 422 / 71B（`Token authorization is invalid`）——证明端点存在且进入正常校验分支；
2. 数组型同类参数 500 / 33B（或 6609B HTML），且响应体是通用 `Server Error`；
3. 负控 `GET /api/v1/zzz` → 404 / 548B、正控 `GET /api/v1/docs` → 200 / 27820B。

## 五、影响边界（如实，别升级）

- 500 响应正文已全文检查：`www/wwwroot`、`releases`、`/var/`、`stack`、`trace`、`Exception`、`.php`、`.env`、`APP_KEY` **零命中** → 无路径 / 堆栈 / 配置泄露。
- 数组型 token 未放行任何业务数据：`categories` / `orders` / `balance` 均拿不到 → **不构成鉴权绕过**。
- 定性：未捕获异常 / 健壮性缺陷，定 **low**。
- 附带观察：该 500 不消耗限速配额。同一 `app_id` 先打 3 次 500 后，仍能正常拿到 5 次 422 再转 429（说明异常分支在限速计数之前抛出，可用于在不消耗配额的情况下免费探测）。

## 六、失败时的常见原因

| 现象 | 原因 |
|---|---|
| 只有 422，怎么改都是 422 | 只测了字符串型，没换成数组；或 `[]` 被 shell / 客户端提前转义成字面量（务必 `-g` 或 `%5B%5D`） |
| 422 而非 500 | 该字段在服务端已做标量类型校验（已修复），或该框架对数组自动 cast |
| 502 / 403 而不是 500 | 中间层（CDN / WAF / 反代）改写了响应；用 `--resolve <host>:443:<源站IP>` 直连源站复测 |
| 200 且返回 token | 提交的 app_id / sign 真实有效，已越过漏洞面 |
| 少了 `Accept: application/json` 就"看起来不一样" | 同一个 500，只是渲染成 6609B HTML 页；判定要按状态码 + 体积双看 |

## 七、复用价值与注意事项

- 该 500 可当作**类型门探针**：字段传数组从 422 跳到 500，说明该字段确实进入了强类型函数（字段存在性 + 类型敏感的分支信号），适合在后续参数 fuzz 里筛「真正被消费的字段」。本环境 500 不回显细节，故仅能做布尔判别。
- **反面教材**：见到「匿名请求回 500」不要直接当成权限回调缺失 / 鉴权绕过。必须补齐三件套——字符串基线、负控 404、正控 200，并全文检查 500 正文是否含路径 / 类名 / 堆栈。本条的结论就是「成立但仅 low」。
- 与同站点其他条目区分：限速分桶键 = app_id 的绕过（`POST /api/v1/token`，medium）、`/wholesale/data` 客户等级越权，与本条是不同缺陷，勿混判。

## 八、修复建议

在进入业务函数前对所有外部标量字段做 `is_string` / `is_int` 严格校验，非标量直接返回 422（与字符串型拒绝路径一致）；同时把未捕获异常纳入统一错误处理中间件，避免 500 与 422 形成可观测的行为差分。