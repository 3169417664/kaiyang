# 8520 /api/health 匿名信息泄露（临时邮箱 / 收件任务系统）

## 前置
- 目标高位端口 HTTP 明文可达（本例 `:8520`）
- 零账号 / 零 Cookie / 零 Authorization
- 必须 `curl --noproxy '*'` 直连（本机或平台 mitm 代理会改写响应，是这类目标最常见的假阴性来源）
- 只读 GET、串行，间隔 ≥1s

## 指纹（信封格式）
- 成功：`{"ok":true,...}`
- 失败：`{"ok":false,"error":{"code":"UNAUTHORIZED","message":"未登录或会话已过期，请重新登录"}}`
- 同站管理接口前缀 `/api/admin/*`

## 复现
1) 主判据（零凭据）
```
curl -sS --noproxy '*' -D - \
  -A 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36' \
  http://<IP>:<PORT>/api/health
```
期望：
```
HTTP/1.1 200 OK
content-type: application/json

{"ok":true,"db":"up","worker":"up","mailboxes":0}
```
字段语义：`db` = 后端数据库可用性；`worker` = 任务/收件 worker 在线状态；`mailboxes` = 邮箱池当前条数（为 0 说明该实例收件数据面为空）。

2) 鉴权对照（必做，排除“整站鉴权失效”误判）
```
for p in /api/admin/stats /api/admin/settings /api/admin/mailboxes; do
  curl -sS --noproxy '*' -o /dev/null \
    -w "$p -> %{http_code} %{size_download}B\n" "http://<IP>:<PORT>$p"
done
```
期望三发均 `401` + `{"ok":false,"error":{"code":"UNAUTHORIZED","message":"未登录或会话已过期，请重新登录"}}`。

3) 基线（可选）：`GET /` 应返回管理 SPA/登录页，确认打的是同一应用。

## 判据（三条同时成立）
- `/api/health` 无凭据 200，且 body 同时含 `db`、`worker`、`mailboxes` 三个字段；
- 同站 `/api/admin/stats`、`/api/admin/settings`、`/api/admin/mailboxes` 无会话均 401；
- 重复两发 body 字节一致（排除偶发/缓存）。

## 结论边界
- 仅证明“匿名可读内部依赖状态 + 邮箱池计数”，属 low 级信息泄露；
- `mailboxes=0` 只说明该实例当前无邮箱，不等于收件接口不可用；
- 若 `/api/admin/*` 也返回 200/业务数据，则升级为管理面未授权，另立条目，不要并入本条。

## 失败常见原因
- 走代理得 `000` 或 HTML 代理页 → 加 `--noproxy '*'`；
- connection refused / 超时 → 端口不通或服务未启动，先确认 `:8520` 开放；
- 200 但 body 只有 `{"ok":true}` 或字段名不同 → 另一套健康检查实现，不算命中；
- 401 / 403 → 该部署把 health 也纳入了鉴权中间件，缺陷不成立；
- 返回 SPA 的 `index.html`（200 + text/html）→ 打到了前端静态路由，确认路径前缀 `/api/health`。