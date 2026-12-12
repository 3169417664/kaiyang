## 一、可认领性判定（决定能否升级为 takeover）
1. 解析目标：`dig +short sub.target.com A/CNAME`。
2. 资产面枚举：`subfinder -d target.com -all -silent | sort -u > subs.txt`；
   `cat subs.txt | dnsx -silent -cname -a -resp > dns.txt`。
3. 对每条 CNAME 目标查可认领指纹（任一命中 = 真实 takeover 候选）：
   - AWS S3：`NoSuchBucket` / `The specified bucket does not exist`
   - CloudFront：`Bad request` + `CloudFront` 且分发已删除（`ERROR: The request could not be satisfied`）
   - GitHub Pages：`There isn't a GitHub Pages site here`
   - Heroku：`No such app`
   - Azure：`404 Web Site not found`
   - Fastly/Shopify/Zendesk 等对应 fingerprint（nuclei -t http/takeovers/ 可批量）
4. 关键区分：
   - **CNAME 指向 AWS ALB / API 网关**（如 `*.elb.amazonaws.com`、裸 ALB IP）：ALB 按 Host 规则路由，**不提供按主机名认领**；DNS 未悬空 → **不可接管**，只能按第三方内容控制/凭据外泄面定级。
   - 只有「目标资源已被删除、供应商允许他人以该名字重新创建」才是可认领悬空。

## 二、不可认领但仍真实的影响：域级 cookie 被动外泄
前提：父域 cookie 为 `Domain=target.com`（或 `.target.com`）且未加 `Secure`，同时该第三方子域开放 80 明文。
实测方法（Playwright，必须真浏览器；curl -b jar 只能证明自己会发，不能证明浏览器行为）：
```js
const {chromium}=require('<playwright路径>');
const b=await chromium.launch({headless:true,args:['--no-proxy-server','--proxy-bypass-list=*','--ignore-certificate-errors']});
const ctx=await b.newContext({ignoreHTTPSErrors:true});
await ctx.addCookies([{name:'token',value:'MARKER_XYZ',domain:'.target.com',path:'/',secure:false}]);
const p=await ctx.newPage();
p.on('request', async r=>{if(r.isNavigationRequest()){const h=await r.allHeaders();console.log(r.url(),h['cookie']);}});
await p.goto('http://thirdparty.target.com/');
```
观察点：导航请求的 `Cookie` 头是否带上 `token=MARKER_XYZ`（http/https 各一次）。
结论口径：这只能证明「第三方运营方/链上位置可被动拿到 JWT」，**外部攻击者无法主动读取第三方日志、也无法强制用户访问**，因此不能算作可利用成果；应作为影响面证据写入报告，并在修复建议中要求去 Domain 化 + Secure + HSTS includeSubDomains。

## 三、第三方 API 面顺手验证（避免假阳性升级）
- 对根/健康检查之外的路由逐个试 `Cookie: token=<本站 JWT>` 与 `Authorization: Bearer <本站 JWT>`；若均 401（`No authorization header provided`）→ 该 API 不认本站令牌，不能作为入口。
- CORS：`OPTIONS` 带 `Origin: https://evil.example` 看是否 reflect + `allow-credentials: true`；若响应体只有 requestId/健康信息，则无可读数据，不要单凭 CORS 反射升级。
- Host 头切换（`Host: target.com / localhost / 内部名`）验证是否存在独立后端：回同一 JSON 说明无隔离也无额外路由。