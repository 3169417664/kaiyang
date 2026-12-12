# FastAPI/Pydantic v2 422 校验错误报文的 schema 半暴露

## 现象
目标 API 使用统一响应封装 + Pydantic v2 校验，非法参数会得到：

    HTTP/1.1 422 Unprocessable Entity
    {"success":false,"data":null,"message":"Validation error: query.limit: Input should be greater than or equal to 1","code":422}

message 的结构恒为：

    Validation error: <位置>.<字段名>: <Pydantic v2 约束文案>

- 位置 ∈ {query, path, body, header, cookie}
- 约束文案形如 `Input should be greater than or equal to N` / `less than or equal to N` / `be a valid integer`（内部标记 ge / le / int_parsing / int_parsing_size）

## 复现（原始报文）
1) 基线，确认免鉴权：

    GET /api/v1/announcements HTTP/1.1
    Host: <TARGET>
    Accept: application/json

    ← 200，JSON 数组，含 id/title/content/type/priority/is_pinned/is_forced/is_enabled/start_time/end_time/created_by/created_at/updated_at

2) 下界：

    GET /api/v1/announcements?limit=0 HTTP/1.1
    Host: <TARGET>

    ← 422 "Validation error: query.limit: Input should be greater than or equal to 1"

3) 上界：

    GET /api/v1/announcements?limit=51 HTTP/1.1
    Host: <TARGET>

    ← 422 "Validation error: query.limit: Input should be less than or equal to 50"

4) 类型（路径参数）：

    GET /api/v1/announcements/latest HTTP/1.1
    Host: <TARGET>

    ← 422 "Validation error: path.announcement_id: Input should be a valid integer"

5) 存在性对照：

    GET /api/v1/announcements/999 HTTP/1.1
    Host: <TARGET>

    ← 404 {"detail":"公告不存在或已禁用"}

## 判读矩阵（后续 fuzz 用）
| 响应 | 含义 |
|---|---|
| 200 + 业务数据 | 字段名对、值合法、无鉴权 |
| 422 且 message 点名 query.X | 字段 X 存在，位置=query，值越界/类型错 |
| 422 且点 path.X | X 是路径参数且强类型 |
| 404 detail=... | 路径合法但资源不存在 |
| 401/403 | 鉴权在参数校验之前，本条只能探到鉴权层 |

## 利用扩展
- 对未知字段接口：先用 `?zzz=1` 或 body `{"zzz":1}` 打一发，若 422 点名 `query.zzz`/`body.zzz` 即确认字段名。
- 取到字段后按 N-1 / N+1 探 ge/le 边界，重建分页与过滤 schema。
- 列表接口常回传内部字段（created_by、is_enabled、时间窗），可直接当数据源。

## 前置与限制
- 需要 python requests 会话（curl 对本类站点可能因 TLS 指纹被 Cloudflare 重置），间隔 ≥0.3s。
- 若见 {"detail":"Not Found"} 说明路由未命中或非 FastAPI 应用。
- 若只有裸 422 无 message，则仅剩 404/422 存在性判据。
- 全程零凭证，属低危信息暴露，价值在给后续鉴权端点 fuzz 定判据。