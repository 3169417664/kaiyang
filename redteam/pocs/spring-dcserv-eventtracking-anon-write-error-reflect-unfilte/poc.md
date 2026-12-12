# Spring 埋点上报 API 匿名可写 + 错误消息无过滤回显用户输入

## 适用场景
目标为 Spring 微服务埋点/事件上报类 API（路径特征 `/dcserv/api/eventTracking/report.json`、`batchReport.json`，POST + application/json，响应统一 `{"data":null,"code":...,"msg":...}`）。多个互为镜像的业务域同构可互换。

## 前置条件
- 无。匿名可访问，无需账号/Token/Cookie。
- 镜像域之间请求完全可互换（同一 payload 三域回显一致）。

## 核心判据
1. **匿名可写**：直接 POST 一条合法事件数组 → HTTP 200 `{"code":0,"msg":"success"}`，无鉴权/无签名/无频控。
2. **数组级结构校验存在**：POST `[]` → `{"code":1001,"msg":"参数错误"}`（说明有反序列化层校验，但业务层零校验：任意字段缺失、枚举外事件值、超长字符串全部放行 success）。
3. **类型校验失败回显原值（本 finding 核心）**：数字字段 `client_ts` 传字符串 → `{"code":1001,"msg":"请求参数类型错误:<用户输入原文>"}`。`<script>alert(1)</script>`、SQL 串、300 字符长串均无过滤、无转义、无截断，原样全量回显。响应为 application/json，若该错误消息被前端管理台/日志系统二次渲染则升级为存储型 output encoding validation 问题。
4. JSON 解析深度上限约 100~120 层（100 层通过，120 层起 `{"code":1001,"msg":"系统繁忙，请稍后再试"}`）。
5. 非 JSON Content-Type（如 text/plain）→ `{"code":1002,"msg":"服务器异常，请稍后重试"}`（Spring 消息转换器按 CT 分发的 catch-all）。
6. nginx `client_max_body_size` 上限介于 20MiB~23.6MiB（显式配置；50000 条事件 23,650,000 字节 → HTTP 413 nginx 默认错误页）。

## 复现命令
```bash
# ① 匿名写入（success 判据）
curl -sk -X POST 'https://TARGET/dcserv/api/eventTracking/batchReport.json' \
  -H 'Content-Type: application/json' \
  -d '[{"event":"landing_page_view","payload":{"landing_page_id":"B"},"app_id":"JHA-056","uid":0,"channel":"","sid":"<32hex>","client_ts":1763000000,"device":"PC","device_id":"<32hex>","user_agent":"Mozilla/5.0","device_brand":"","device_model":"","fp_version":"1.0.0","device_fingerprint":"fp_0123abcd","sdk_version":"1.1.2","app_version":"1.0.0","event_id":"<32hex>"}]'
# 期望：{"data":null,"code":0,"msg":"success"}

# ② 结构校验探针
curl -sk -X POST 'https://TARGET/dcserv/api/eventTracking/batchReport.json' \
  -H 'Content-Type: application/json' -d '[]'
# 期望：{"data":null,"code":1001,"msg":"参数错误"}

# ③ 反射回显核心 PoC
curl -sk -X POST 'https://TARGET/dcserv/api/eventTracking/batchReport.json' \
  -H 'Content-Type: application/json' \
  -d '[{"client_ts":"<script>alert(1)</script>","event":"landing_page_view","payload":{"landing_page_id":"B"},"app_id":"JHA-056","uid":0,"channel":"","sid":"aaa","device":"PC","device_id":"bbb","event_id":"ccc"}]'
# 期望：{"data":null,"code":1001,"msg":"请求参数类型错误:<script>alert(1)</script>"}

# ④ 深度上限 / Content-Type 分发 / 413 上限按需追加
```

## 证据边界（定级理由，别夸大）
- **落库未证实**：5000 条合法事件延迟 0.87s（≈纯传输开销，处理时间≈0）；同一 event_id 重复上报 5 次响应与延迟无唯一约束冲突分叉。响应侧无法证明数据真实入库，因此「归因投毒/埋点投毒」的业务影响不成立，按「匿名可写 + 反射回显」定级 low。

## 常见失败原因
- body 不是 JSON 数组（单对象）→ 走不到类型校验路径，直接参数错误或 success 分叉。
- 本机有 HTTP 代理时回包可能被代理页改写：加 `--noproxy '*'` 或显式 `-x` 指定出口。
- 想验证反射时必须故意让数字字段类型错误（如 client_ts 传字符串）；类型正确的请求走不到错误消息分支。
- 413 探针注意 nginx 上限定在 20~23.6MiB 之间，1MiB 以下的默认限速场景别误判。