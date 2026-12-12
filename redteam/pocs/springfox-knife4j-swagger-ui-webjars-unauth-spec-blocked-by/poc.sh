# Springfox 2.9.2 Swagger UI + knife4j 匿名暴露（spec 被网关封装）——复现记录

## 环境
- 入口：https://<HOST>/swagger-ui.html
- 链路：CloudFront（地域封禁）→ 正常 DNS；另有一条 AWS Global Accelerator（<GA_IP>）→ ALB → nginx 多 vhost 直连通道
- 后端：Spring Boot + Springfox 2.9.2 + knife4j-vue；网关对未登记路径返回自研 JSON 信封

## 复现请求/响应原文

### 1) 匿名打开 Swagger UI
```
GET /swagger-ui.html HTTP/2
Host: <HOST>
User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/124.0 Safari/537.36
```
```
HTTP/2 200
content-type: text/html
content-length: 3318
last-modified: Wed, 11 Nov 2026 02:22:58 GMT
server: nginx
access-control-allow-origin: *
access-control-allow-credentials: true
access-control-allow-headers: Origin, X-Requested-With, Content-Type, Accept, Authorization,token,r,time

<title>Swagger UI</title> ...
<script src="webjars/springfox-swagger-ui/springfox.js?v=2.9.2"></script>
```

### 2) knife4j 文档壳
```
GET /doc.html HTTP/2
Host: <HOST>
```
```
HTTP/2 200
content-length: 1495

<noscript>...knife4j-vue doesn't work properly without JavaScript...</noscript>
<script src="webjars/js/app.f645a8de.js"></script>
```

### 3) webjars 静态资源
```
GET /webjars/springfox-swagger-ui/springfox.js HTTP/2
Host: <HOST>
```
```
HTTP/2 200
content-type: application/javascript
content-length: 96207
```

### 4) CORS 预检
```
OPTIONS /swagger-ui.html HTTP/2
Host: <HOST>
Origin: https://<HOST>
Access-Control-Request-Method: POST
```
```
HTTP/2 204
access-control-allow-origin: *
access-control-allow-methods: GET, POST, PUT, DELETE, OPTIONS
```

### 5) 利用上限：spec 被网关 404 封装
```
GET /v2/api-docs HTTP/2
Host: <HOST>
X-Requested-With: XMLHttpRequest
Accept: application/json
Referer: https://<HOST>/doc.html
```
```
HTTP/2 404
content-type: application/json
content-length: 107

{"result":500,"info":"The system is busy, please try again later.","data":null,"arrs":null,"success":false}
```
`/swagger-resources`、`/swagger-resources/configuration/ui`、`/swagger-resources/configuration/security`、`/v3/api-docs`、`/v3/api-docs/swagger-config` 全部同一 404 信封。

### 6) 双通道一致性（直连 GA，不经 CloudFront）
```
GET /swagger-ui.html HTTP/2
Host: <HOST>
（curl --resolve <HOST>:443:<GA_IP>，或直连 <GA_IP> 并设置 Host 头）
```
```
HTTP/2 200, content-length: 3318, md5 603e0ac7a9a15a76d5131d6e3ab77ed3
```
与 CDN 通道取回的同一文件 md5 完全一致 → 部署侧公开面，非 WAF 旁路产物。

## 结论
- 可直接确认：后端为 Springfox 2.9.2 + knife4j，文档面公网可访问，CORS 允许 `*` 且允许携带凭据。
- 未获得：接口清单（spec 路由全部被网关白名单挡掉），因此定级 low。
- 副产品：该网关的 404 JSON 信封（五段式 result/info/data/arrs/success + 中文繁忙提示）可作为路径存在性 oracle，用来在同品牌其他子域上批量判别真实路由。