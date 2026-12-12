# 负面情报：tactics-strategy 资源代理的内网 SSRF 绕过判死

## 测试前提
- 两个入口：`/asset-cache/<URL-encoded>`（通用）、`/img-original/<URL-encoded>`（仅 image/*）
- 直连内网变体（IP 字面量、十进制、userinfo 混淆等）此前已测：一律 403/26B
- 抓取出口实测为 Cloudflare 边缘（httpbin.org/ip 经代理回显 origin=2a06:98c0:3600::103,172.70.248.206）

## 关键技巧：不要用会校验目标的跳转服务
httpbin.org / httpbingo.org 的 `/redirect-to?url=` 会对私网/IP 字面量目标直接返回 403（实测），会把「跳板自身的保护」误判成「目标代理拦截」。
**用 postman-echo.com**：`https://postman-echo.com/redirect-to?url=http%3A%2F%2F127.0.0.1%2F` 直接返回 `302 Location: http://127.0.0.1/`，不做校验。

## 实测结果
| 探测 | 结果 |
|---|---|
| /asset-cache/ + postman 跳转 → https://example.com/ | 200 / 577B Example Domain（X-Cache MISS，确认跟随 302） |
| /img-original/ + postman 跳转 → https://httpbin.org/image/png | 200 / 8090B image/png（确认跟随 302） |
| 两者 + postman 跳转 → http://127.0.0.1/ | 403 / 26B「Origin returned error: 403」 no-store |
| /asset-cache/ + postman 跳转 → http://169.254.169.254/latest/meta-data/ | 403 / 26B 同上 |
| http://01010101.08080808.rbndr.us/（公网配对） | 530 / 26B「Origin returned error: 530」 |
| http://01010101.7f000001.rbndr.us/（公网+回环） | 530 / 26B |
| http://3.221.253.123.sslip.io/ip | 200 JSON（自定义 DNS 名本身可用） |
| http://127.0.0.1.sslip.io/ | 530 / 26B |

## 判读
- 26B「Origin returned error: <code>」只透传上游状态码：httpbin.org/status/403 经代理同样得到 403/26B，/status/404 → 404/26B。不能单凭 26B 403 断定是应用拦截。
- 530 = Cloudflare「Origin DNS error」：出口解析器拒绝把「响应指向回环/私网」的 DNS 名交出去（sslip 私网映射即 530），rbndr.us 连公网配对都 530，重绑定竞态无法发生。
- 结论：重定向跟随 + 重绑定两条私网绕过均失败；内网 SSRF 在 Cloudflare Worker 出口模型下判死，后续不必在同一代理上重试。

## 相关正面能力（仍可用）
- 该代理是「CF Worker 通用 fetch + 状态码透传」，可用来探测目标出口能解析/访问哪些公网域名，并读到上游状态码（403/404/530），但对内网/回环/元数据无价值。