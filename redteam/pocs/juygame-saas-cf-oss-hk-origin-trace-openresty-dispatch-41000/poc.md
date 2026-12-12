# juygame 类 SaaS 博彩站点源站架构溯源（CF → OSS 静态桶 → SaaS openresty API 网关 → dispatch 游戏服）

## 前置条件
- 无需任何凭据（全流程匿名只读）。
- 本机先 `unset http_proxy https_proxy all_proxy`（残留坏代理会制造"Host 命中源站"假象，见方法论条目 proxy-host-header-false-origin）。
- 工具：curl、openssl、crt.sh、FOFA。

## 架构结论（溯源终点）
```
浏览器 → Cloudflare（104.18.24.151 / 25.151，CF 边缘证书 Google Trust Services WE1）
  ├─ 静态资源/主域 → 阿里云香港 OSS 桶（真实"源站"之一）
  │    对外 CNAME: web-al-oss-0pg1b30139v.scf777.net
  │    真实桶域名:  c1orvq-30013-ppp.oss-cn-hongkong.aliyuncs.com
  │    真实 IP:     47.79.65.170（HK，可绕 CF 直读）
  └─ /hall/api/* → b777ema.juygame.com（SaaS 游戏 API 网关，openresty）
       响应头: x-saas-server-id、x-trace-id、acw_tc（阿里云 WAF cookie）
       再往后是 dispatch 分配的游戏逻辑后端（未暴露，无登录态全部 41000）
```

## 复现步骤

### 1. 子域拓扑（crt.sh）
```
curl -s 'https://crt.sh/?q=%25.juygame.com&output=json'
```
判据：CN=juygame.com，子域 juyi88 / b777ema / 52jygame.com.juygame.com。
- juyi88.juygame.com → CNAME ytsou-web-30013.mmbaicdn.com → CF
- b777ema.juygame.com → CNAME ytsou-api-30013.mmbaicdn.com → CF（**API 入口**）
- 52jygame.com.juygame.com → 无解析

### 2. 挖出真实 OSS 桶（绕 CF 直读）
2.1 主站任意一个 OSS 404 错误 XML 会暴露桶域名 `web-al-oss-0pg1b30139v.scf777.net`；主站响应头带全套 `x-oss-*`（如 x-oss-request-id）即坐实静态走 OSS。
2.2 DNS 链：`web-al-oss-0pg1b30139v.scf777.net` CNAME → `c1orvq-30013-ppp.oss-cn-hongkong.aliyuncs.com` → 47.79.65.170。
2.3 绕 CF 直连桶（IP + 对外 CNAME 当 Host）：
```
curl -sk -H 'Host: web-al-oss-0pg1b30139v.scf777.net' https://47.79.65.170/ssocdn.json
curl -sk -H 'Host: web-al-oss-0pg1b30139v.scf777.net' https://47.79.65.170/normal/dscdn.json
```
判据：HTTP 200 + `{"current":"30013","history":[]}` —— ipacdn/ssocdn 调度文件匿名可直读，绕 CF 成功。

### 3. API 源站层 = SaaS openresty 网关
```
curl -sk https://b777ema.juygame.com/hall/api/netstat/point/get/static
```
判据：
- 404 页是 openresty 默认页（网关指纹）；
- 全部 /hall/api/*（netstat/point/get/static、domain/lobby/domainMatch、active/category 等）返回 200 JSON `{"err_code":41000,"msg":"Failed to obtain server"}`；
- 响应头有 `x-saas-server-id: b58c75bf9-xxx`、`x-trace-id`、`acw_tc`；
- CORS 全开：allow-origin:*，expose 头含 X-Trace-ID / newjwt / token。
结论：dispatch 层未给该域分配游戏服（或需要会话），游戏逻辑后端不可匿名达。

### 4. 同 SaaS 平台扩展面（FOFA）
```
FOFA: header="x-saas-server-id"
```
判据：命中 38673 台同平台边缘（gocache/openresty/nginx，153.43.x / 185.164.59.x / 138.113.156.x / 65.9.126.126 等）。同平台客户旁证：535bet8.com、888brl.org、milwin.bet、tg000.vip 等。
- 另一 CDN 边缘（如 cdnapiif 形态节点 65.9.126.126）可用 `openssl s_client -servername b777ema.juygame.com` + Host 同名命中同一后端，但节点不稳（一次 200 后转握手失败）。

### 5. 前端 JS 泄露的域名调度机制（定位后续打点）
抓 `/assets/theme-0/chunk-closure-*.js`（Vue + rolldown 构建，data-template-type=lobby v7.6.7）：
- probePath：`{api:/ipacdn.txt, oss:/ssocdn.json, pay:/fzcdn.txt, web:/cocos/bewcdn.json}`；
- apiDomain/ossDomain 由服务端 siteURLInfos 下发 + localStorage 缓存 + 失败回退 fback_domain；
- HTML preconnect 域（cloudfront 仿冒域名，l→1）→ CNAME fastliii.com CDN（172.65.218.121，server: gocache）→ 转发到 ap-east-1 的 S3 风格后端。

## 失败时的常见原因
1. 全部 /hall/api/* 41000 ≠ 站点停摆：可能是缺会话头。**证伪/突破条件：带真实浏览器登录态重放 dispatch 请求，应返回游戏服列表。**
2. 主域 /api/*、/hall/api/* 被 OSS 404 页吞掉（静态桶回退）——API 只能走 b777ema 子域，别在主域上死磕。
3. CDN 边缘 SNI 直连偶发握手失败：节点不稳，换边缘 IP 重试。
4. web.archive.org 离线时无历史 DNS 可查，改走 FOFA 证书/header 溯源。
5. 41000 若持续且换登录态无效，说明 dispatch 对该域确实未分配游戏服，转入 SaaS 平台侧（x-saas-server-id 指纹）打同平台其它客户。