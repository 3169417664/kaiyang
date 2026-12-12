# investing.com API 网关未授权暴露全量 OpenAPI（可复现记录）

## 1. 前置条件

- 目标：`https://endpoints.investing.com`（同族姊妹网关 `https://endpoints.forexpros.com`，规范里同时列为 server）
- 不需要任何 Cookie / Token / 账号；仅需 443 可达
- Cloudflare 未拦截 `/swagger/*` 路径（本环境直连即通）
- Windows 执行机用 `curl.exe -k`；若本机有全局代理/TUN（fake-IP、Clash 等），必须加 `--noproxy '*'`

## 2. 请求与命中判据

### 2.1 Swagger UI 存在性

```bash
curl -sk --noproxy '*' -o /dev/null -w '%{http_code} %{size_download}\n' \
  https://endpoints.investing.com/swagger/index.html
# 实测：200 4602
# 正文关键串：<title>Swagger UI</title>
```

### 2.2 拉取完整 OpenAPI 3.0 规范

```bash
curl -sk --noproxy '*' \
  https://endpoints.investing.com/swagger/swagger.json -o swagger.json
# 实测：HTTP 200，1247422 字节（~1.24MB）
```

响应头部与元数据（实测）：

```json
{
  "openapi": "3.0.x",
  "info": { "title": "Investing endpoints", "version": "1.0.0" },
  "servers": [
    { "url": "https://endpoints.forexpros.com" },
    { "url": "https://endpoints.investing.com" }
  ],
  "paths": { "...": "共 339 项" }
}
```

### 2.3 解析与挑靶点

```python
import json
d = json.load(open('swagger.json', encoding='utf-8'))
print(d['openapi'], d['info'])
print('servers:', [s['url'] for s in d.get('servers', [])])
print('paths:', len(d['paths']))          # 339
for p in sorted(d['paths']):
    if any(k in p for k in ('user', 'email', 'profile', 'notification', 'conversation', 'memory')):
        print(p)
```

## 3. 泄露内容中的高价值靶点

| 路径 | 含义 |
|---|---|
| `/users/v1/users?ids=…&domain_id=…` | users 微服务批量用户读取（ids 数组式参数） |
| `/users/v1/email` | 按 id 取用户邮箱 |
| `/users/v1/user-data-profile` | 用户画像 |
| `/notification-settings/v1/toggles` | 通知设置开关 |
| warren AI `conversation` / `memory` 接口 | AI 会话与记忆相关数据面 |

同时泄露：

- 内部微服务划界（users / notification-settings / … 各服务路径前缀）
- 全部接口路径、必填参数、请求/响应 schema
- 鉴权头名称：`x-token`
- 参数校验顺序：`ids` 参数校验先于鉴权执行

## 4. 鉴权边界的定性探测

```bash
curl -sk --noproxy '*' -i \
  'https://endpoints.investing.com/users/v1/users?ids=1&domain_id=1'
# 实测：HTTP 400
# {"message":"no credentials provided"}
```

判读：

- `400/401 + "no credentials provided"` → 接口存在、已路由到 users 微服务、需要 `x-token`
- `404` → 路径不存在或被网关丢弃（不要与"鉴权失败"混淆）
- 由于参数校验先于鉴权，缺 `ids` 可能先返回参数错误，不能当成"未授权可取数"

## 5. 失败时的常见原因

| 现象 | 原因 / 处理 |
|---|---|
| 403 + Cloudflare 1020 | CF 规则拦 `/swagger/*`；换出口 IP、加浏览器 UA，或改试 `/swagger/v1/swagger.json`、`/v3/api-docs`、`/swagger/doc.json` |
| 200 但正文是 HTML + `index-<hash>.js` | SPA 回落假命中，不是 Swagger |
| 必须钉 Host/SNI | 用 `--resolve endpoints.investing.com:443:<IP>` 时仍要保留正确 Host |
| 直接 404 | Swagger 已关闭或被路由白名单排除 |

## 6. 后续利用方向（谨慎、限授权范围）

1. 从 339 条路径里筛只读 GET 接口，按微服务前缀分组；
2. 对每组取 1–2 条做无凭据探测，区分 `400 no credentials` / `401` / `200 有数据`；
3. 命中"接口存在"后，评估是否可用其他微服务的低权限凭据跨服务调用（网关信任边界）；
4. ids 类参数只做极小范围对照实验（自己的 id vs 他人 id），限速 ≥1s/请求，禁止对写接口做变更。

> 本条证据仅覆盖"规范文件可未授权下载"，未证明可无凭据读取用户数据；不要据此直接宣称全量用户信息泄露。