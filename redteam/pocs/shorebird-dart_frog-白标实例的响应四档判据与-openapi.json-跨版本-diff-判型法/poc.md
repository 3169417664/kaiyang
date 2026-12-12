## 匿名响应五档判据（实测补正：原写"四档"，404/160 单列）

| 观察 | 含义 |
|---|---|
| 401 / 160B JSON `user_unauthorized` | 主应用 catch-all 鉴权闸门（随机不存在路径同样 401，不能据此判路径不存在） |
| 404 / 160B JSON `user_get_user_not_found` | 可选鉴权 handler 匿名分支（仅 /api/v1/users/me；带任意 Authorization 变 401，不消费 query/body 身份字段，写方法 405） |
| 404 / 15B text/plain `Route not found` | dart_frog 子路由上游未命中（如 /api/v1/patches/） |
| 404 / 128B JSON `route_not_found` | 分组独立 404 handler（如 /api/v1/diagnostics/*） |
| 405 / 0B | handler 存在、方法不符，早于鉴权 → 该 op 匿名可达 |
| 400 / ~90B `*_malformed_request_body` | 匿名进入业务 handler、空体校验失败 |
| 200 / 104B `{"patch_installs":{value,per_second,as_of}}` | 未声明匿名只读计数 /api/v1/stats（openapi 无此路径，低危信息面） |

## /openapi.json 跨版本 diff 判型（本实例四版演进）
388302 → 390810（+RolloutStep schema）→ 391969（timed-rollout 灰度字段/错误码）→ 404076（patch-linking：PatchLink、RollbackPatchRequest、link_key 查询参数、400/409 描述）。
四版恒定：70 paths / 100 operations、顶层 `security: [{"apiKey":[]},{"oauthJwt":[]}]`、servers=https://api.shorebird.dev/api/v1、`security:[]` 恒为 3 个（GET diagnostics/gcp_download、GET diagnostics/gcp_upload、POST patches/check）。
结论：功能迭代（灰度→补丁关联）不等于攻击面增量；判型以「operations 数量 + 每 op security 声明 + servers」为准，不以字节数变化为准。

## 实测边界（匿名可达面）
- 匿名可达写面只有 POST /api/v1/patches/events（未声明遥测 sink，空体 400/91，合法 schema 204，write-only）
- diagnostics 两条返回 Google V4 签名测速 URL（object uuid 每次刷新，无对象名可控、无越权读）
- 其余全部落 401/160 主闸

## 采集注意
- `curl --noproxy '*' --resolve <host>:443:<ip>` 直连，串行 ≥0.5s、不跟随 3xx
- 响应体落盘避开 /tmp（tmpfs 易满会静默截断 404KB→4K/80K，造成"目标响应变短"的假结论），落任务工作目录并 sha256 复测