# Spring Boot 后台 /v1/applications/* 匿名返回微前端拓扑 + 全量菜单树/RBAC

## 适用面
Angular/微前端 SPA + Spring Boot REST 后台，路由形如 `/v1/applications/...`。
前后端分离部署，后端未对这些只读配置接口做鉴权兜底。

## 前置
- 目标 443 可达；零 Cookie / 零 Authorization。
- 强烈建议原生直连（Python socket+ssl 固定 SNI，或 curl --noproxy '*' --resolve）；
  代理/fake-ip 会造出假 200/假 JSON，是本类第一误判源。
- 接口清单来源：从 SPA 主 bundle / chunk 正则抽 `/v1/...` 路由，再逐个只读回打；
  不要靠目录爆破猜。

## 三个关键请求
    # 1) 微前端拓扑（profile 按名称，不是数字）
    GET /v1/applications/all-front-url/PROD HTTP/1.1
    Host: <HOST>
    Accept: application/json
    → 200 {"<app>":"/<route>", ...}

    # 2) 内部开发端口（LOCAL 档）
    GET /v1/applications/all-front-url/LOCAL
    → 200 {"<app>":"http://localhost:42xx", ...}   # 泄露内部服务端口映射

    # 3) 全量菜单树 + RBAC 权限常量
    GET /v1/applications/<app>/menus/PROD
    → 200 大 JSON（本例 24–27KB/应用；4 个应用合计 368 节点、151 条去重前端路由、11 个 FEP_* 权限常量）
    样本字段：{"id":1,"app":"<app>","title":"...","url":"...","permissoes":["FEP_MASTER",...],"locked":true,...}

## 判定「真的是匿名可达、且进了控制器」
- 合法 app + 合法 profile → 200 业务 JSON；
- 合法 app + 数字 profile（如 /all-front-url/1）→ 404 {"message":"Profile inválido"}
  ⇒ 参数校验在控制器里，不是鉴权兜底；
- 非法 app（如 /applications/<不存在的app>/menus/PROD）→ 404 {"message":"App inválido"}；
- 未知路径 → 500 兜底；
- 需要 token 的接口做对照（如 /v1/usuarios/permissoes → 403 "CPF não localizado no token"）。
这组差分能证明「控制器可达 + 无鉴权」，而不是 SPA 回落页。

## 价值
- 精确测绘管理后台路由（用户/权限/报表/上传等管理面路由）与 RBAC 模型（权限常量名 → 菜单项映射），
  为后续越权/功能面测试提供地图；LOCAL 档还泄露内部开发端口。
- 不含业务 PII（只有路由与权限元数据），定级一般为 medium。

## 失败原因
1. 走代理/fake-ip → 假 200（SPA index.html）或假 404；必须直连。
2. profile 写成数字 → 404 被误判「接口不存在」。
3. 子域大小写/Host 不匹配 → 边缘 404。
4. 只打一个 app 就收工：每个 app 的菜单树不同，需逐个枚举（本例 4 个应用）。