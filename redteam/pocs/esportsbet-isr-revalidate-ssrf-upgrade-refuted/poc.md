## 背景
Next.js on-demand ISR webhook（/api/revalidate*/）无鉴权时，常见升级思路是利用 res.revalidate 的内部回源校验请求（报错 Invalid response 200 即证明内部 fetch 已发出）构造源站 SSRF。本靶标实测该思路全部堵死，判据可复用到同类部署。

## 证否的路线与判据
1) Host 头注入：CloudFront 分发对 Host 有白名单——带 evil.example.com / 127.0.0.1 / 169.254.169.254 的 POST 全部在边缘 403（"Bad request" / Forbidden HTML），到不了源站。判据：改 Host 后若出现 CloudFront "Bad request" 403 页即边缘白名单。
2) path 操纵：res.revalidate('/') 的路径在服务端代码写死。判据：homepage 接口的错误字符串 "Failed to revalidate /: ..." 中路径恒为 /，body/query 传 {"path":"/x"} 或 ?path=/x 均不改变它。
3) X-Forwarded-Host 注入：错误逐字节不变即不生效。
4) 带端口 Host（esportsbet.io:3000）关键判据：被 CloudFront 放行但错误仍为 "Invalid response 200"——若内部 fetch host 来自请求 Host，:3000 应产生 ECONNREFUSED（安全组未开）或带 x-nextjs-cache 头的成功响应，二者皆未出现 → 内部回源目标恒定、与请求头无关。
5) 缓存面：x-nextjs-cache 头被 CloudFront 剥除导致重验证判定永远失败 → ISR 缓存从未失效，无缓存投毒/穿透放大。

## 剩余影响
未鉴权 POST（~87B）触发源站整页 SSR 渲染（376KB）= 资源放大 DoS 原语，仅此而已。

## 命令
```
curl -sk -X POST 'https://<host>/api/revalidate/homepage/' -H 'Host: evil.example.com'   # 403 = 边缘白名单
curl -sk -X POST 'https://<host>/api/revalidate/homepage/' -d '{"path":"/probe123"}'    # 错误里路径仍为 / = path 写死
```