## 判据
1) 经 CF 的正常请求返回 403 + `cf-mitigated: challenge`（或速率限制 429）。
2) 直接请求若能看到 `x-amz-apigw-id` / `x-amz-cf-pop` / `via: ...cloudfront.net` 即说明前置于 CloudFront。
3) CloudFront 是多租户 anycast，边缘节点按 SNI/Host 找租户分配；连接任意边缘 IP + 正确 SNI 即可命中该分配，绕过前置 CDN/WAF。

## 取边缘 IP
```
dig +short A d1.awsstatic.com
# 3.171.61.71 / 3.171.61.36 ...
```
任意公网 CloudFront 边缘 IP 均可。

## 直连（保留 SNI/Host）
```
curl -sk --noproxy '*' --resolve '<sub>.<domain>:443:<CF_EDGE_IP>' \
     -D - 'https://<sub>.<domain>/'
```
响应应出现 `x-amz-apigw-id`，且无 CF 头。

## 想要被记录代理留痕时（CONNECT 到 IP、SNI 仍是租户名）
```
curl -sk --connect-to '<sub>.<domain>:443:<CF_EDGE_IP>:443' -D - 'https://<sub>.<domain>/'
```
记录代理会抓到一条 Host=<sub>.<domain> 的流量，便于绑定 finding。

## 坑
- 仅对确实存在 CloudFront 分配（别名/证书中含该主机名）的主机有效；其余主机 TLS 握手失败（curl exit 35）。
- 若目标只是 DNS CNAME 到 CloudFront 但分配已删（悬空），则是 takeover 面而非绕过。
- `/` 返回 `{"message":"Missing Authentication Token"}` 是 API Gateway 未匹配路由的正常回显，不代表不通；业务路径需按方法（POST/GET）试探。
- 探到业务路由后，重点检查：api_key 是否被服务端忽略（不传/伪造仍 200 = 盗用服务端付费 key）、CORS 是否 `*`、是否有限速（顺序/并发计数）。