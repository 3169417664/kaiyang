# SPA 静态前端根路径 config.json / build.json 未授权读取（泄露生产后端 API 基址）

## 适用面
React/Vue SPA 纯静态托管（nginx 静态服务 / COS·S3·OSS 静态桶 / CDN）。前端把运行时配置外置成 webroot 根下的 config.json（axios baseURL 的来源），构建元数据 build.json 同目录。凡"任意未知路径都回落 index.html"的 SPA 站，信息收集阶段都值得先打这两个文件。

## 前置条件
- 无需账号/无需认证，目标 443 可直连。
- curl -k（自签/CDN 场景）；本机若有系统代理，加 --noproxy '*' 防污染判定。

## 复现命令与判据
1) 主判据——读运行时配置：
   curl -s -k -i https://<HOST>/config.json
   命中：HTTP/2 200 + content-type: application/json + 百字节级体积，
   正文含 apiUrl / GAMeasurementID / intercomAppId 之类键。
2) 旁证——读构建元数据：
   curl -s -k https://<HOST>/build.json
   命中：200 + {"version":"x.y.z-<build> (<commit>)"}。
3) 排除 SPA 回退假阳性（必做对照）：
   curl -s -k https://<HOST>/<随机不存在路径>
   对照：未知路径回落 484B text/html 的 index.html，而 /config.json 返回 application/json
   且体积不同 ⇒ 是真实静态文件，不是 SPA 兜底。
4) 定性"泄露的 API 域是否由本域代理"：
   POST https://<HOST>/<业务前缀>/config  （Content-Type: application/json，body {}）
   若 405/404（nginx 直接拒）⇒ 前端域纯静态、不代理 API，泄露的 apiUrl 是独立生产后端域
   （是否在授权范围内交规划者判断）。
5) 证明 apiUrl 即真实业务入口（可选）：
   GET /assets/index-<hash>.js 拉主 bundle（本例 3257761B），
   grep baseURL / apiUrl 与业务路径前缀 ⇒ 还原完整接口清单（本例 50+ 个 /player/* 业务接口）。

## 本次实测泄露值
apiUrl=https://api.production.rubyscion.tech/；GAMeasurementID=GTM-5Q2HK2CG；
intercomAppId=j85qnwfw；build version=1.0.0-15590 (807ec36)。
（GTM/Intercom 客户端 ID 本就随页面公开，价值在于跨资产关联同运营者的其他站点。）

## 后续可做
- 用 apiUrl 把前端全部业务接口（登录/注册/KYC/支付/提现/兑换）映射到生产 API 域，做定向未授权/逻辑测试。
- build 版本号用于比对公开仓库/历史构建，找已知漏洞窗口。
- 前端域 POST 业务前缀 405 证明"静态域不代理 API"，避免把测试流量误打在静态域上白费预算。

## 失败常见原因
- /config.json 返回 401/403 或回落 index.html ⇒ 文件不存在或被网关挡：换 /config.js、
  /env.json、/settings.json、/runtime-config.json、/app.config.json 等变体。
- 返回的是 CDN 缓存旧值 ⇒ 加随机 query、对照 cache 头（如 cf-cache-status / x-cache）。
- 本机系统代理污染判定 ⇒ curl --noproxy '*'。