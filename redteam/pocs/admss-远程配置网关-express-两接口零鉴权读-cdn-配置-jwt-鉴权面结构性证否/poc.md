# admss 远程配置网关两接口零鉴权 + 「admss 无 JWT 鉴权面」证否

## 前置条件
- 目标域名走 CDN，直接按域名访问恒 403；必须**源站直连 + Host 头**。
- 两个方法 ID（24-hex）来自 APK dexstrings 泄露，非枚举所得——24-hex 空间不可猜。

## 复现请求
```bash
# 接口1：H5 应用 CDN 域名分发配置
curl -sk --noproxy '*' 'https://103.41.0.227/api/5abce29f24bcae0192c1cc05/5f855041df9ada02b83e8f48' \
  -H 'Host: admss.shurongdai.cn'
# → 200 {"code":0,"success":true,"fromCache":true,"data":{"cache":"0","htmlHost":["https://mrongshu.xxx/rongshu/"],"staticFileHost":["https://sc.xxx/rongshu/"]}}

# 接口2：第二配置端点
curl -sk --noproxy '*' 'https://103.41.0.227/api/5abce29f24bcae0192c1cc05/5f8553cedf9ada02b83e8f49' \
  -H 'Host: admss.xxx.cn'
# → 200 同构，htmlHost=[dym/d1/d2/d3.xxx.cn/rongshu]，staticFileHost=[img.xxx.cn,...]
```

## 判据
- 无任何 Cookie/头即 200 + `code:0` JSON → 零鉴权成立。
- 错误方法 ID → `{"code":404,"message":"没有匹配到相应接口"}`。
- 带错 token / 不带 token 响应字节一致 → 无鉴权层。

## 方法 ID 枚举证否（关键结论）
同尾字节递增枚举 5f8553cedf9ada02b83e8f4a~55 与 5f855041df9ada02b83e8f4a~55（24 发）全部 404"没有匹配到相应接口"。除 APK 泄露的这 2 个方法 ID 外无法枚举其它方法（24-hex ID 空间不可猜）。

## JWT 线系统性证否
admss 实质是 App 远程配置网关（H5 包 CDN 域名分发），**非 JWT 管理后台**：
- 全 worker trace / kb / FTP 产物中从未出现 admss 的 JWT 密钥或 token；
- 两个端点无任何鉴权层（带错 token/不带 token 响应完全一致）；
- /api/v2/api-docs 恒 400 参数错误（POST→404 未知路径，仅 GET）；
- ffuf dir-common 10769 词对 /api/* 无第三路由。
结论：伪造管理 token 调数据接口枚举用户/订单/放款数据的路线**结构性不成立**。

## 失败常见原因
- 按域名直接访问（走 CDN）→ 403，必须直连源站 IP + Host 头。
- 猜测其它 24-hex 方法 ID → 必 404，别浪费预算。
- 想从 admss 找鉴权端点/密钥 → 无此攻击面。

## 证伪条件
若 APK/前端 bundle/其它渠道再挖出新的 24-hex 方法 ID（尤其 login/user/order 语义）且带鉴权响应差异，则「无 JWT 面」结论作废需重评。