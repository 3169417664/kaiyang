# COOC 渠道管理后台暴露 + dymapi dev 网关线索（子域侦察沉淀）

## 前置条件
- 目标域名全量子域枚举已完成（subfinder/dnsx/httpx）。
- 中间层存在按域名封 80 的访问控制：直接 `curl http://*.shurongdai.cn` → `msg: xxx:80 is ban`。
- 绕法：用源站 IP + Host 头直连（源站 120.133.61.170 / 103.41.0.227）。

## 复现步骤
1. 取 COOC 前端全量 JS：
   curl -sk -H 'Host: cooc.shurongdai.cn' https://120.133.61.170/assets/index-d6419e6e.js -o cooc_full.js
   判据：HTTP 200 / ~107KB，Vue3+Vite SPA。
2. 提取后端地址与环境枚举：
   grep -oE 'orion[^" ]{0,60}|dymapi[^" ]{0,60}' cooc_full.js
   判据：
   - initApiUrl = https://orion.shurongdai.cn:8443
   - env != "production" 时 apiUrl = https://dymapi.shurongdai.cn + /orion/...
   - 环境枚举数组含 dymapi / daily1 / daily2 / daily3
   - 前端路由含 /user/login、/user/getCaptcha、/channelManager、/app/bi-register、/app/bi-list、/app/auth-manager、/app/power-manager
3. 探活 dymapi dev 网关：
   dymapi.shurongdai.cn CNAME testenv.rongdns.com → 175.25.16.36
   curl -sk -H 'Host: dymapi.shurongdai.cn' http://175.25.16.36/
   判据：403 但返回定制错误页（1492B，非 nginx 默认）→ 网关存活。
4. 探 coocapi 业务后端状态：
   curl -sk -X POST -H 'Host: coocapi.shurongdai.cn' https://120.133.61.170/user/login -d '{}'
   判据：200 返回「系统升级中」维护页（4208B 模板）→ 业务后端当前关闭，入口在但未拿数据。

## 基础设施测绘结论（同主体证据）
- ns1(47.92.211.54) / ns2(119.23.217.91)，mail(42.156.140.99 阿里邮局)
- grafana / tools / flyoverdaily 为内网 172.18.34.x 域名（不可直连，仅供横向参考）
- download / sc 为移动 CDN
- img.shurongdai.cn/group1 与 cardimg.shurongdai.cn/group2 为 FastDFS 图片集群，与官网静态资源直接同源共用 → 坐实同主体基础设施

## 失败常见原因
- 走默认域名 80 端口 → 被「按域名封 80」中间层拦截（msg: xxx:80 is ban），必须换源站 IP + Host 头。
- 走记录代理时 502/000 多为代理路径问题，先 --noproxy 对照再下结论。
- coocapi 返回「系统升级中」≠ 打通，是维护页模板，别误判为业务响应。