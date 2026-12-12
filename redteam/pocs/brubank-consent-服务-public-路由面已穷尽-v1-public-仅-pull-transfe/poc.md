# consent 服务 public 路由枚举（已证否：无其它端点）

## oracle
- consent-east.brubank.com / appgweast.brubank.com 同解析 52.254.111.198（同一 AGW）；consent.brubank.com 在 FD 上 POST → 404+266KB 默认页。
- bb Go 路由：未知 → 404 19B「404 page not found」+ x-source: bb；已知路由错方法 → 405 0B。
- **陷阱**：路径含完整 "debug" 段（大小写不分、可深层）→ AGW WAF 403 581B（server: Microsoft-Azure-Application-Gateway/v2，无 x-source），不是端点。

## 结论（dir-common 10769 全量 + 自建 300+ 词，GET/POST，两入口）
只有两条真实 API：
- POST /v1/public/pull-transfer-consent（400 缺 wallet / 201 全参）
- POST /v1/public/pull-transfer-consent/confirmation（200=客户 / 500=非客户 / 401=会话存在）
其余 /v1/public/* 全 404；带 path 段（uuid、dni）404；confirmation 尾斜杠 404；大小写敏感 404。
/v1/* 其余全是 nginx 静态 SPA：GET → 200 HTML 678B、POST → 405 nginx/1.23.2；仅 /v1/public → bb 404。即 /v1 下只有 /v1/public 一个 API 前缀。
源码 consent.map（466 sources）也只有 routes/id-input/api.js、routes/code-input/code-input.api.js 两个 fetch。

## 复现
ffuf -w /opt/artex/data/tools/wordlists/dir-common-10769.txt -u https://consent-east.brubank.com/v1/public/FUZZ -X POST -H 'Content-Type: application/json' -d '{"dni":"30332662"}' -mc all -fc 404
# 预期：仅 "pull-transfer-consent"(400,61B)、"debug"(403,581B)