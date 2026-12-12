# earth API 管理面：springfox Swagger UI 非预期暴露 + 10105/502 对照枚举 controller

## 前置条件
- 目标：earth 域（源站 103.41.0.227，SNI vhost earth.shurongdai.cn）
- 必须直连源站绕 CDN/WAF：`curl -k --noproxy '*' --resolve earth.shurongdai.cn:443:103.41.0.227 https://earth.shurongdai.cn/...`
- 带 UA（如 Chrome/130）；无 UA 裸 GET 部分路径会 502 干扰判断。

## 判据（核心 oracle）
- 未知路径 `/earth/zzz/qqq` → **502 Bad Gateway (nginx)**：说明不是网关 catch-all。
- 命中真实 controller 前缀（任意子路径，如 `/earth/user/zzz`）→ **200 `{"message":"permission_session timeout.","code":10105}`**。
- 因此「10105 vs 502」就是 controller 存在性 oracle：用名字字典枚举 `/earth/<name>/x`，10105 即命中。

## 已确认存在的 controller 命名空间
user / order / customer / sms / api / config
- 潜在高价值数据接口：`/earth/user/export`、`/earth/order/export`、`/earth/customer/list`（均 10105，无会话拿不到数据）
- GET → 10105 permission_session timeout；POST → `{"code":10001,"message":"服务异常"}`
- cookie/header/body 注入尝试获取会话均无效（另条 2029 已证否）。

## Swagger UI 暴露
- `GET /earth/swagger-ui/` → 200:3129B，springfox 3.0.0 静态分发包页
- `GET /earth/swagger-resources` → 200 `[]`（docs 列表被清空，/v2/api-docs 也 10105，拉不到文档）
- `GET /earth/swagger-resources/configuration/ui` → 200 UI 配置 JSON
- 注意：部分记录中该路径被误写为 "swagger-resoucommand execution validations"，正确拼写为 swagger-resources。

## 匿名可用对照（存活判据）
- `GET /earth/app/get/version` → 200 `{"code":0,"message":"成功","data":"2.19.4","success":true}`
- `GET /earth/captcha/apply` → 10001

## 失败常见原因
- 走了 CDN/代理没加 --noproxy/--resolve → 被拦截层 403/TLS eof
- 没带 UA → 部分 GET 直接 502，误判 controller 不存在
- 以为 10105 是统一 fallback → 先打 `/earth/zzz/qqq`，回 502 才能确认路由区分有效
- 想从 swagger 拉接口文档 → resources 列表已清空，别浪费时间，改用 10105 oracle 字典枚举

## SNI vhost 面补充（同源站）
www 域 200:41157 官网；主域 200:12498 官网；eris/pluto SNI 命中；landing/h5 403:146；其余 22 个候选域（download/img/cardimg/user/orion/src/m/api/admin/app/dymapi/stage-api 及旁证域）全部落 200:4208 默认「系统升级中」维护页，无独立 vhost。