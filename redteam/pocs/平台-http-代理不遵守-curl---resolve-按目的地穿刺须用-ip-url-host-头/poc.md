## 现象
- `curl -sS -k -x http://127.0.0.1:8788 --resolve www.aeget.com:443:127.0.0.1 https://www.aeget.com/...` 仍返回 200/256（若 --resolve 生效，127.0.0.1:443 无服务应失败）。
- 说明代理对 CONNECT 自行解析目标域名，--resolve 只影响 curl 直连场景。

## 正确做法
1. 定向到指定 IP：
   `curl -k -x http://127.0.0.1:8788 -H 'Host: www.aeget.com' https://23.145.196.2/futures/fapi/market/...`
2. 需要 SNI 的站点：`openssl s_client -proxy 127.0.0.1:8788 -connect <IP>:443 -servername www.aeget.com`
3. 结论：任何「按 --resolve 分流到 origin/edge 再对比」的历史结论都需复核，可能全部打在同一个代理解析结果上。

## 复用价值
用于 CDN/边缘/源站多副本对比、WAF 绕过测试、修复是否同步到各层的取证。