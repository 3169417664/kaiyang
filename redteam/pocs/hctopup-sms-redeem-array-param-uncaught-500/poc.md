# sms 兑换站 /api/redeem/* 非字符串参数 → 未捕获异常 500（类型门探针）

## 一、前置条件

- 入口：`https://sms.<主域>/api/redeem/{status,replace-number,start}`（HCTopup 系兑换站，JSON API）
- 零账号 / 零 Cookie / 零兑换凭证即可触达
- **请求头三件套缺一不可**：
  - `Origin: https://sms.<主域>` —— 精确白名单，不带或带错先回 `403 {"error":"请求来源无效"}`
  - `Referer: https://sms.<主域>/`
  - `Content-Type: application/json`
- 通道：本环境 curl 直连 / 经本机出口代理均可达；无条件先做正控，再判阴性
- 只做只读探测，不构造真实卡密，不尝试兑换他人凭证

## 二、复现步骤（含正控 / 负控）

### 0) 可达性对照（缺这步容易把网关 404 误判成漏洞不存在）

```bash
T=https://sms.<主域>
curl -sS -o /dev/null -w 'home=%{http_code}/%{size_download}\n' "$T/"
# 期望 200 / 24319B
curl -sS -o /dev/null -w 'neg=%{http_code}/%{size_download}\n' "$T/api/nope"
# 期望 404 / 43B {"error":"接口不存在"}
```

### 1) 基线：字符串型参数走正常业务校验

```bash
curl -sS -X POST "$T/api/redeem/status" \
  -H "Origin: $T" -H "Referer: $T/" -H 'Content-Type: application/json' \
  -d '{"redemptionId":"abc","redemptionToken":"def"}' \
  -w '\n%{http_code} %{size_download}\n'
```

期望：

```
HTTP 403 / 46B
{"success":false,"error":"兑换会话无效"}
```

### 2) 触发：同一字段换成非字符串

```bash
for v in '[]' '{}' 'null' '0' 'false'; do
  curl -sS -X POST "$T/api/redeem/status" \
    -H "Origin: $T" -H "Referer: $T/" -H 'Content-Type: application/json' \
    -d "{\"redemptionId\":$v,\"redemptionToken\":$v}" \
    -w "  <= $v  %{http_code} %{size_download}\n"
done
```

期望五档全部：

```
HTTP 500 / 49B
{"success":false,"error":"服务暂时不可用"}
```

### 3) 第二入口：/api/redeem/replace-number

body 字段相同（`redemptionId` / `redemptionToken`），5 档非字符串同样 500 / 49B；字符串档 403 / 46B `{"success":false,"error":"兑换会话无效"}`。

### 4) 第三入口：/api/redeem/start（turnstile 分支）

```bash
# a) 空串 / 非字符串：未做前置有效性校验，直接进下游崩溃
curl -sS -X POST "$T/api/redeem/start" \
  -H "Origin: $T" -H "Referer: $T/" -H 'Content-Type: application/json' \
  -d '{"cardCode":"","turnstileToken":""}' -w '\n%{http_code} %{size_download}\n'
# 期望 500 / 49B  {"success":false,"error":"服务暂时不可用"}

# b) 非空字符串：进入真实 siteverify 校验
curl -sS -X POST "$T/api/redeem/start" \
  -H "Origin: $T" -H "Referer: $T/" -H 'Content-Type: application/json' \
  -d '{"cardCode":"","turnstileToken":"x"}' -w '\n%{http_code} %{size_download}\n'
# 期望 403 / 46B  {"success":false,"error":"人机验证失败"}
```

`turnstileToken` 传 `null` / `false` / `0` / `true` / 数组 / 整个字段缺失，均落回 500 / 49B 同一文案。

## 三、判据（三条同时成立才算命中）

1. **字符串基线** → 403 / 46B，业务层明确拒绝（`兑换会话无效` / `人机验证失败`），证明端点存在且走到正常校验分支；
2. **非字符串** → 500 / 49B，响应体仅 `{"success":false,"error":"服务暂时不可用"}` 一行通用文案；
3. **正控** `GET /` → 200 / 24319B、**负控** `GET /api/nope` → 404 / 43B `{"error":"接口不存在"}`，排除路由缺失与统一拦截层。

字节数是硬判据：**49B = 崩溃分支，46B = 业务拒绝分支**，两者不可混淆。

## 四、影响边界（如实，不要升级）

- 500 响应体全文检查：类名、文件路径、行号、`stack`、`trace`、`.php`、`/www`、`DB`、`SQL` **全部 0 命中** → 无信息泄露。
- 非字符串参数**未放行任何业务数据**，也未改变任何状态 → **不构成鉴权绕过 / 越权 / 兑换逻辑绕过**。
- 定性：未捕获异常 + 输入校验缺失的健壮性缺陷，定 **low**。
- 有意义的只是「分叉」本身：该字段确实进入了强类型业务函数（字段存在性 + 类型敏感性信号）。

## 五、证伪条件

- 非字符串参数返回 400 / 422 且带正常校验文案 → 已修复，本结论不成立；
- 500 响应体含任何内部实现细节（类名 / 路径 / 行号 / 堆栈）→ 应改判为信息泄露，不再按 low 处理；
- 50x 来自 CDN / WAF 边缘（而非源站业务层）→ 需 `--resolve` 直连源站复测；本环境已用正控 200 与负控 404 排除。

## 六、失败时的常见原因

| 现象 | 原因 |
|---|---|
| 一律 403「请求来源无效」 | 漏了 `Origin: https://sms.<主域>` 或写成 http / 带端口 / 带尾斜杠不一致 |
| 一律 404「接口不存在」 | 打到了错误子域（多子域站群，兑换面只在 sms 子域）或路径大小写不符 |
| 只有 403 从不 500 | 只测了字符串型；必须换成 `[]` / `{}` / `null` / `0` / `false` 才进崩溃分支 |
| 502 / 403 / 挑战页 | 中间层（CDN / WAF）改写；换出口或 `--resolve` 直连源站复测 |
| 500 但体积不是 49B | 站点版本不同（框架换了错误信封）；按「是否通用文案 + 有无泄露」重新判，别硬套字节数 |

## 七、复用价值

- **类型门探针**：同一端点内，字符串 → 4xx 业务拒绝、数组 → 5xx，可作为「这个字段到底有没有被服务端消费」的布尔判别器，用来在参数 fuzz 里筛掉一堆死字段。
- **反面教材**：见到匿名 500 不要直接当作鉴权缺失 / 权限绕过。必须补齐三件套（字符串基线、负控 404、正控 200），并全文 grep 500 正文是否含路径 / 类名 / 堆栈。本条结论就是「成立但仅 low」。
- 与同族条目区分：B2B 批发 API 的 `/api/v1/*` 数组入参 500（token/sign/timestamp/nonce/app_id）是另一套后端；本条只在 sms 兑换站三端点成立，勿混判。

## 八、修复建议

进入业务函数前对所有外部字段做 `is_string` / 类型断言，非标量统一返回 422 并复用业务拒绝文案；把未捕获异常纳入统一错误处理中间件，消除 500 与 403 之间可观测的行为差分。