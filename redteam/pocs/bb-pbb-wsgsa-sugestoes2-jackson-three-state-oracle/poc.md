# BB /pbb/rest/WsGSA/sugestoes2：Jackson 反序列化三态 oracle

## 契约（WADL）
```xml
<resource path="/sugestoes2">
  <method id="getSugestoes" name="GET">
    <param name="termoBusca" style="query" type="xsd:string"/>
    <representation mediaType="application/json"/>
  </method>
</resource>
```
`termoBusca` 的字符串内容被当作 JSON 反序列化为内部 VO（字段含 `${keyword, termo, pagina, site}`）。

## 三态判读表
| 输入（URL 编码后的 termoBusca） | HTTP | body | 耗时 | 含义 |
|---|---|---|---|---|
| `{"a":1}`（未知字段） | 200 | 2B `{}` | ~2s | 绑定失败，异常被吞 |
| `{"termo":"artexq1"}` | 200 | 0B | ~37s | 绑定成功，进上游查询 |
| `{"termo":123}` | 200 | 0B | ~42s | 数字被 Jackson 强转 String |
| `{"termo":true}` | 200 | 0B | ~37s | 布尔同样强转 |
| `{"termo":["a","b"]}` | 200 | 2B `{}` | ~2s | 数组不能转 String |
| `{"termo":"a","limit":5}` | 200 | 2B `{}` | ~2s | 未知字段被拒 |
| `{"termo":"a","KEYWORD":"x"}` | 200 | 2B `{}` | ~3s | 字段名大小写敏感 |
| `{"keyword":"a"}` | 500 | 61042B `<title>Erros</title>` | ~4s | 合法字段但 termo=null |
| `{"termo":null}` | 500 | 61042B 同上 | ~4s | 同上 |

两次 500 页仅差 Cloudflare `__CF$cv$params` 的 ray/timestamp，正文无类名/栈。

## 判据
1. 200/0B 与 200/2B `{}` 与 500/61KB 三态稳定可复现；
2. 数字/布尔可入上游、数组被拒 → 证明 termo 为 String 且 Jackson 默认强转；
3. 未知字段一律 2B → 证明 `FAIL_ON_UNKNOWN_PROPERTIES=true`。

## 用法
- 枚举合法字段名：候选字段 + `termo` 一起提交，回 0B 说明字段合法，回 2B 说明不存在；
- 枚举字段类型：用数字/布尔/数组/对象分别试，0B 表示可强转，2B 表示类型不符。

## 边界
- 上游对任何词（含唯一标记与真实词）都回 0B，无数据回显；
- 无类名、无栈、无内部字段值；
→ 仅信息泄露/指纹，定低危。

## 失败排查
| 现象 | 原因 |
|---|---|
| 400/403 | termoBusca 未整体 URL 编码，或边缘拦截 |
| 全 2B | 参数名/服务变更，查 WADL |
| 全 500 | 上游依赖故障 |
| 超时 | 客户端超时 < 37s，需 ≥60s |