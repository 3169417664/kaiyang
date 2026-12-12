# CPA Manager Plus 管理面板匿名精确版本指纹（/health + X-CPA-* 响应头透传）

## 原理
- CPA Manager Plus（CPAMP）是 CLIProxyAPI 的管理面前端 fork；对 `/v0/management/*` 下非保留头子路径（如 `cpamp/status`），admin key 校验失败时它并不拦截，而是把请求原样透传给底层 CLIProxyAPI（caller-auth 透传设计）。
- CPAMP 管理面中间件在鉴权执行前就向响应写入 `X-CPA-Version` / `X-CPA-Commit` / `X-CPA-Build-Date`（并配 `access-control-expose-headers` 主动暴露该头族），因此未认证请求即可拿到底层网关 fork 的精确版本+commit。
- 叠加 `/health` 泄露 CPAMP 自身版本（service/version/commit/buildDate），两层版本指纹均可匿名精确采集，可对照各自开源仓库（github.com/seakee/CPA-Manager-Plus、seakee/cli-proxy-api）做定向源码审计与 Nday 匹配。

## 前置条件
- 无需任何凭据，公网直接可访问；CF 前门与直连均可复现。

## 复现步骤

### ① CPAMP 自身版本（Manager Plus fork）
```
curl -sS https://<CPAMP_HOST>/health -D-
```
判据（满足即成立）：
- HTTP 200，无 401/403；
- 响应体 JSON 含 service=cpa-manager-plus、version（如 v1.12.10-cpa.1）、commit（40 hex）、buildDate。

实测回显：
```
HTTP 200
{"buildDate":"2026-09-20T12:10:22Z","commit":"9c6f5b98c9e76094c6376dfd85ce1123e090c562","ok":true,"service":"cpa-manager-plus","version":"v1.12.10-cpa.1"}
```

### ② 底层 CLIProxyAPI fork 版本（经透传通道，无需任何凭据）
```
curl -sS -D- "https://<CPAMP_HOST>/v0/management/cpamp/status"
```
判据：
- 响应为 401 `{"error":"missing management key"}`（预期，鉴权失败）；
- 但响应头仍含 `x-cpa-version` / `x-cpa-commit` / `x-cpa-build-date`（如 v7.2.148-cpa.7 / 67592496fb4feaf421d17b04c41e24f1c7c8a009 / 2026-09-20T20:04:10+08:00），且 `x-cpa-support-plugin: 1`；
- `via: 1.1 Caddy` 佐证透传链。

同族阴性对照（用于确认头来自透传而非 builtin）：
- GET `/v0/management/plugins/` → 401 invalid_admin_key，无 X-CPA-* 头（CPAMP builtin 自行处理，不透传）；
- GET `/v0/resou…/plugins/` → 404 空体 via Caddy（透传 CPA）。

## 判据总结
两层版本（Manager Plus fork + CLIProxyAPI fork）的 version+commit+buildDate 均可零凭据采集即为成立。拿 commit 后到开源仓库精确定位代码版本，筛该版本已知漏洞与源码 diff。

## 失败常见原因
- /health 被要求认证或只返回 `{"ok":true}` —— 则 CPAMP 层版本结论不成立；
- 目标部署在透传前剥离 X-CPA-* 响应头，或仅在管理 key 验证成功后才写该头 —— 则底层版本结论不成立（可在鉴权失败分支实测确认）；
- 直接打底层 CLIProxyAPI 管理面时该头同样存在（CPA 设计行为，非配置错误），注意区分“经 CPAMP 透传通道”这一增量判据。

## 严重度定位
信息泄露级（低）：无凭据泄露、无功能影响，仅为精确版本指纹，用于后续定向源码审计/Nday 匹配的输入。