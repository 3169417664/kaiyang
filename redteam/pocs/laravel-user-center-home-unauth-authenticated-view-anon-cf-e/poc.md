# Laravel 用户中心 /home 未挂 auth 守卫 → 零 Cookie 匿名渲染认证区

## 前置
- 目标为 Laravel 系（路由受 auth:sanctum 之类的守卫保护，登录后进 `/home` 之类用户中心）。
- 无需账号、Cookie、Authorization。
- 目标在 Cloudflare 后面时，需把域名钉到可用的边缘 IP：
  `--resolve <HOST>:443:<CF_IP>`（本例 104.21.37.127）。
- 本机有系统代理/代理池时**必须** `--noproxy '*'`，否则拿到的代理页 200 会被误判成漏洞。

## 请求（匿名）

```http
GET /home HTTP/1.1
Host: <HOST>
User-Agent: Mozilla/5.0
Connection: close
（无 Cookie / 无 Authorization）
```

```bash
curl -s -o pg__home -w '%{http_code}:%{size_download}' \
  --noproxy '*' --http1.1 \
  --resolve <HOST>:443:<CF_IP> \
  https://<HOST>/home
```

## 回显（本例）

```
200:18741
HTTP/1.1 200 OK
content-type: text/html

<title>站点名</title>
... Welcome ! ...
... Balance 0.00 $ ...
... Add Funds ...
... BTC / LTC / USDT(TRC20) 收款地址栏 ...
... Payments History / Profile / Logout ...
```

页面结构与登录后的用户中心一致，而请求未携带任何凭据。

## 阴性对照（必做）

```http
GET /api/user HTTP/1.1
Host: <HOST>
（无 Cookie）
```

```
HTTP/1.1 302 Found
location: https://<HOST>/login
```

结论：应用**确实**存在 auth:sanctum 守卫，`/api/*` 被保护；`/home` 这条 web 路由是漏挂守卫的那一条。没有这条对照就不能排除「整站本来就公开」。

## 判据
1. 匿名 GET 返回 200，且正文含只有登录态才有的元素（Welcome / Balance / Add Funds / Logout / 收款地址 / 订单历史）；
2. 请求头里确实没有任何 Cookie/Authorization；
3. 同站至少一个受保护接口返回 302/401（证明守卫存在，漏洞是「漏挂」而非「无鉴权设计」）。

## 边界与影响口径
- 本条目证实的是**认证区页面可匿名访问**（垂直/水平访问控制缺失），不等于已读到真实用户数据。
- 本例后端 DB 配置为 root/空口令（`storage/logs/laravel.log` 持续报 `SQLSTATE[HY000] [1045]`），余额/订单接口打不通，因此只到「页面匿名渲染」这一层。
- DB 恢复后同一入口即成为用户数据暴露入口；若页面内表单可提交且无 CSRF 校验，应继续验证写侧（改资料/下单/加余额）——写侧成立才升级为 Critical。

## 横向扩展
同族路径批量对照 `/api/user` 的 302：

```
/home /profile /dashboard /account /orders /payments /wallet /settings /user /my /index
```

以及带尾斜杠 / 大小写变体；每条记录 200 与体积，只有「200 + 认证区元素」算命中。

## 失败常见原因
1. 经过系统代理/代理池 → 代理错误页 200（本类第一误判源）；
2. 命中 CDN 缓存或 WAF challenge 页（体积异常小、含 JS challenge）；
3. 该路由其实有守卫，返回的只是游客版首页（正文无余额/订单号）；
4. `--resolve` 的 IP 不对，落到未绑定 vhost 的默认页。