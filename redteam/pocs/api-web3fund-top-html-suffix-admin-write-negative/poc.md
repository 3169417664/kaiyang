# 阴性情报：admin 配置写路由 + .html 后缀 = 鉴权层放行但无写入

## 已实发矩阵（无 Cookie / 无 Authorization，id=999999，单发不重试）

| 请求 | 结果 | body |
|---|---|---|
| PUT /api/admin/announcements/999999（基线，无 .html） | 401 | 空 0B |
| PUT /api/admin/announcements/999999.html（{} 及真实字段合法体均试） | 400 | `{"timestamp":...,"status":400,"error":"Bad Request","path":"...999999.html"}` |
| DELETE /api/admin/announcements/999999.html | 400 | 同上形状 |
| PUT /api/admin/banners/999999（基线） | 401 | 空 0B |
| PUT /api/admin/banners/999999.html | 400 | `{"timestamp":...,"status":400,...,"path":"/api/admin/banners/999999.html"}` |
| DELETE /api/admin/banners/999999.html | 400 | 同上 |
| PUT /api/admin/networkconfigs/999999（基线） | 401 | 空 0B |
| PUT /api/admin/networkconfigs/999999.html（{} 及真实字段合法体均试） | 404 | `{"timestamp":...,"status":404,"error":"Not Found","path":"/api/admin/networkconfigs/999999.html"}` |
| DELETE /api/admin/networkconfigs/999999.html | 404 | 同上 |
| PUT /api/admin/contractconfigs/999999（基线） | 401 | 空 0B |
| PUT /api/admin/contractconfigs/999999.html | 404 | `{"timestamp":...,"status":404,...,"path":"/api/admin/contractconfigs/999999.html"}` |
| DELETE /api/admin/contractconfigs/999999.html | 404 | 同上 |

## 判读

- 401→400/404 且响应头含 `vary: Origin`、`x-content-type-options: nosniff`、`x-frame-options: DENY`、`cache-control: no-store` ⇒ 安全层确被 `*.html` 放行，请求进入 Spring 应用（非 nginx）。
- 但所有响应都是 **BasicErrorController 形状（含 timestamp/status/error/path）**，无 2xx、无控制器业务 JSON、无 Hibernate/约束异常 500。
- **400 归因**：announcements/banners 换用 bundle 真实字段合法体仍 400 ⇒ 不是 body 校验失败，而是 `@PathVariable` 的 Long 类型转换在方法调用前失败（"999999.html" 非数字），方法体未执行。
- **404 归因**：networkconfigs/contractconfigs 的路径变量是字符串型，被 `.html` 污染成 "999999.html" 后按 id 查不到 → not-found 分派；同 URL 的 GET 在既有记录里返回 405 `Allow: PUT,DELETE`，证明映射存在；合法体 PUT 仍 404 且不落库 ⇒ 无写入。
- 结论：**四族写路由 + .html 的上限 = 「鉴权层被绕过」，不产生创建/更新/删除，也不回显 schema。** 无需清理（未造出记录）。

## 源码出处（字段名只取 bundle，不猜）

`/opt/artex/data/tasks/245/i8951/chunks/`：
- `Banners-DKqd1qvx.js`：`put(\`/admin/banners/${e.id}\`)` / `delete(\`/admin/banners/${t}\`)`，字段 `{id,imageUrl,linkUrl,title,description,sortOrder,active}`
- `Announcements-Cg-3UQoR.js`：`put(\`/admin/announcements/${h.id}\`)` / `delete(\`/admin/announcements/${i}\`)`，字段 `{id,title,content,sortOrder,active}`
- `SystemConfigs-DLBLKrws.js`：`put(\`/admin/${n}configs/${r.id}\`)` / `delete(\`/admin/${s}configs/${e.id}\`)`，n∈{network,contract}；network `{network,name,chainId,rpcUrls,isActive,isTestnet}`，contract `{network,contractKey,address,isActive}`

## 复跑

`bash /opt/artex/data/tasks/245/i36157/probe.sh`（15 发，产物 .body/.hdr 成对）。

## 下一步不要做什么

- 不要再对上述四族发 PUT/DELETE（含 .html 变体、矩阵参数/编码分号变体——后者已在 #28486 证否）。
- 若还要在 admin 写面找价值，方向应是「路径变量为字符串且不参与主键查询」的写路由（如 system-config/{key}），或 bundle 之外的路由；但 #28486 已证 system-config 的 DELETE 也只到 500 且无副作用。