# 健康探针未鉴权放行，匿名泄露后端存储技术栈

## 一句话
`/health` 与 `/healthz` 被授权中间件白名单放行，匿名 200 返回的不只是存活状态，而是**逐一点名后端存储组件及其可用性**（`db.ok`、`sqlite`、`postgres` 三个布尔值，62 字节定长 JSON）。同站 `/swagger/v1/swagger.json`、`/appsettings.json`、`/metrics`、`/version` 全部 302 → `/login`，说明这是"被显式保留未鉴权"的探针，而不是授权中间件整体失效。

## 前置条件
- 目标可达（有 CDN/Cloudflare 代理即可，不必拿源站 IP）
- 无需任何账号 / Cookie / Token / X-Api-Key

## 复现
```bash
H=https://<target>
# 1) 主判据（连同响应头一起看，确认是 JSON 而不是 SPA 兜底页）
curl -s -D - "$H/health" -o body.txt
#   200 + content-type: application/json; charset=utf-8
#   {"status":"ok","db":{"ok":true,"sqlite":true,"postgres":true}}

# 2) 别名复现（排除单点偶发，应逐字节一致）
curl -s "$H/healthz"

# 3) 阴性对照（证明不是全站可读）
for p in /swagger/v1/swagger.json /appsettings.json /metrics /version; do
  printf '%-32s %s\n' "$p" "$(curl -s -o /dev/null -w '%{http_code}' "$H$p")"
done   # 期望全部 302，location: /login

# 4) 数据面口径确认：日志查询 API 需要 OIDC 会话，返回登录页 HTML 而非数据
curl -s -o /dev/null -w '%{http_code} %{content_type}\n' "$H/api/logs"
```

## 判据
| 观察 | 含义 |
|---|---|
| /health 200 + JSON 含 db 对象与具体引擎名 | 命中：白名单放行且响应未最小化 |
| /healthz 同字节数同 JSON | 非单点偶发 |
| 同站 swagger/appsettings/metrics/version 全 302 | 只此探针被放行，排除"中间件整体失效"误报 |
| /api/logs 返回 text/html 登录页 | 数据面仍需会话，影响止于技术栈 |

## 失败 / 易误判
- 返回 401/302：该端点已被纳入鉴权（已修复）或前缀不同，本条不成立。
- 返回 HTML：是 SPA 兜底页，不是探针；看 content-type 与字节数。
- 只有 `{"status":"ok"}` 而无 db 明细：属正常最小化探针，不构成信息泄露，不要据此上报。
- 加 Cookie / 自定义头后结构变化：说明响应按身份定制，结论需重做。
- 打不开时先换出口（本类站常见直连超时/被边缘层改写），不要直接判定"端点关闭"。

## 影响
低危但可直接用于后续选路：点名了 sqlite（文件面：本地库/文件读写路径）与 postgres（连接面：5432 探测、弱口令、连接串泄露）。日志平台本身天然留存上游完整请求头，"存储栈 + 日志平台"组合对横向有额外价值。