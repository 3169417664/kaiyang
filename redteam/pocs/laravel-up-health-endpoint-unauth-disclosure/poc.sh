# Laravel `/up` 绕过人机验证

## 现象
`GET /` 被滑块验证中间件拦下（返回 1710B 验证页），但 `GET /up` 由框架默认注册、
无鉴权、无验证，直接 200：

```
GET /up HTTP/2
Host: wap.redboat.me
```
→ `HTTP 200`，body 16487B 的完整业务页（应用覆盖了 `/up` 视图时则为
「Application up」健康页）。

## 判据
- 无 cookie、无 XSRF-TOKEN、无滑块轨迹，直接 200 且不是 1710B 的验证页；
- 对照：同一 IP 上 `GET /` 返回 1710B 验证页。

## 用途
1. 证明验证码中间件**路径白名单覆盖不全**——继续试 `/up`、`/health`、`/api/health`、
   `/horizon`、`/telescope`、`/livewire/*` 等框架内建路由；
2. 200 说明后端与 DB 均健康，可作存活/可用性判断；
3. 若应用覆盖了 `/up` 视图，可能顺带泄露框架版本与部署信息。

## 失败常见原因
- Laravel < 11 没有内建 `/up`（需手工注册）→ 404；
- nginx `location = /up { deny all; }` → 403；
- 走代理 → 000 假阴性。