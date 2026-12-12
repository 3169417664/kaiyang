## 结论（负面情报）
`/api/proxy/media/download_url` 只能读，不能写；即使能写也不是服务端外发点。

## 实测证据（2026-11-13, task#13）
1) 读（匿名）:
`curl -sk https://test-officialadmin.devadcs01.top/api/proxy/media/download_url`
→ `{"code":0,"msg":"操作成功","data":{"url":"https://test-official.devadcs01.top/files/广告消耗统计 (1).xlsx","remark":"4.63KB","updater":"anxia","updateTime":"2026-11-13 18:15:44"}}`
生产 officialadmin.adcs02.top 同请求逐字段一致。
2) 写（全负）:
POST / PUT / PATCH / DELETE 同 URL，body `{"url":"...","remark":"4.63KB"}`
→ 全部 `{"code":6000,"msg":"请求转发失败: {0}"}`
绕过尝试：`X-HTTP-Method-Override: PUT`、`?_method=PUT`、带有效 anxia token → 仍 6000。
路径变体 12 条（downloadUrl / updateDownloadUrl / download_url/update / edit / config/download_url / /api/proxy/download_url 等）→ 6000 或 6001「非法的请求路径」。
3) admin-api 面无 media 写入:
- 48 个模块探针 `/api/admin-api/<m>/probe-nonexist`：只有 `system`（统一鉴权过滤器，任意子路径 code:10）、`auth`、`payment` 存在；media/config/setting/file/upload/download/supermarket 等均 Spring 原生 404。
- 有效 token 下 `/system/config/list|save`、`/system/setting/get|save`、`/system/media/list|save`、`/system/file/list`、`/system/download/list`、`/system/common/saveConfig|getConfig` 全部 `{"code":6003,"msg":"资源不存在"}`。
- 仅 `/system/common/uploadFile`、`/system/common/getAllOptions` 为 405 POST-only 存在；匿名 POST uploadFile → `{"code":10,"msg":"login.token.invalid"}`。
4) 权限面:
anxia@devadcs01.top / daliang@devadcs01.top（Test123456 现登录）getPermissionInfo 权限集相同，仅 system:personal / system:money / system:pay:list / system:adSupermarket / system:pay:createOrder / system:manager，无配置管理类。
5) 前端语义:
test-official 官网 bundle（official_B0a73FyJ.js）唯一用法：`fetch('/api/proxy/media/download_url')` → `window.open(data.url,"_blank")`，客户端跳转，不是服务端拉取。

## 判据（快速封线三连）
① 方法差分：GET code:0 vs 其它方法 6000（且错误串与不存在路径相同）→ 网关只读白名单；
② 模块枚举：admin-api 无 media/config 模块；
③ 前端语义：window.open/fetch 客户端消费 → 非服务端 sink。

## 证伪条件
- /api/proxy 白名单新增 media 写路径（非 GET 返回非 6000）；
- admin-api 出现 media/config 模块且高权 token 可写；
- 拿到超管/运营后台账号可见"媒体下载配置"页 → 重启 OOB 分叉测试。

## 旁支
`/api/admin-api/system/common/uploadFile`（POST-only、需登录）疑似官网 `/files/` 的上传入口（download_url 正指向 /files/广告消耗统计 (1).xlsx），可能是"上传+改配置"两步写入链的一环，可单开意图验证。