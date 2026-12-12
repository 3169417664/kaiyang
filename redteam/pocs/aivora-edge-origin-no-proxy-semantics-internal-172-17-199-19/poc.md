# 判据矩阵（21 枪，每枪单变量、≥4.6s）

## 边缘 104.166.162.42（CW / openresty）
| 形态 | 结果 | 锚 |
|---|---|---|
| POST /operations/api/common/host {} （基线） | 200/523B | data.domain=http://172.17.199.191/common/host |
| 绝对URI http://172.17.199.191/common/host，Host: api | 403/348B | X-CCDN-FORBID-CODE: 040001（sha1 2207b02e） |
| 绝对URI http://api.aivora.com/operations/api/common/host（对照） | 200/118B | code=10001，sha1 8b81d07f ⇒ 形态被接受并转发 |
| CONNECT 172.17.199.191:80 / :2375 | 400/556B | sha1 c79e5105（不支持 CONNECT） |
| Host: 172.17.199.191 / :2375 | 403/348B | 040001 |
| X-Original-URL / X-Rewrite-URL = http://172.17.199.191/common/host | 200/118B | 8b81d07f（头被忽略，与随机路径同锚） |
| X-Forwarded-Server: 172.17.199.191 | 404/548B | 65f3537c（nginx 404） |
| Host: 172.17.199.191 + X-Forwarded-Host: api.aivora.com | 403/348B | 040001（XFH 不能顶替 Host） |
| 绝对URI http://api.aivora.com@172.17.199.191/… | 400/154B | 解析层拒绝 |
| kline.aivora.com + XFH: api 载体复投上述三类 | 403/400/403 | 与 api 载体一致 |

## 源站 101.44.168.59（CW / CloudWAF 前置）
| 形态 | 结果 | 锚 |
|---|---|---|
| 基线 POST 同请求 | 200/523B | 源站可直连，无 429 |
| 绝对URI 内网 | 404/2178B | CloudWAF「未找到」页 e4354d98 |
| 绝对URI 自身（对照） | 429/100B | Access denied（请求行含 URL 触发 WAF） |
| Host: 172.17.199.191 | 404/2178B | 同 sha1 e4354d98（无该站点） |
| CONNECT :2375 | 400/549B | 不支持 |

## 结论与回捡
- 两层的 403/040001 与 404/CloudWAF 都是「站点白名单/无此站点」，不是取源失败；零内网正文、零 Docker /version JSON。
- fact#66676 的 data.domain 只是后端配置字符串，不等于通道可达。
- 回捡：CDN 站点配置/authority 校验变更、边缘换版或支持 CONNECT、新 upstream 代理、/operations 下发新内网地址。