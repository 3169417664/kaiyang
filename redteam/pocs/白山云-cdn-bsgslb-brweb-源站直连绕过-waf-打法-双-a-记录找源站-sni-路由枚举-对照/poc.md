# 白山云 CDN（bsgslb/BrWeb）源站直连绕过

## 判据
1. 子域 CNAME 到 *.v.bsgslb.cn 或响应头 Server: BrWeb / x-ser: iXXXXX_cYYYY / x-cache: ... (cloudsvr) → 白山云边缘。
2. 找真源站：同域其它子域（如业务 API 域）可能不走 CDN 而直挂双 A 记录；逐一解析收集候选源站 IP。
3. 对候选源站 IP:443 用已知业务域名做 SNI 轮询（curl -k --resolve host:443:IP），返回与 CDN 路径 byte-identical 的响应 → 坐实源站。
4. 对照实验定 WAF 位置：同一请求分别打「DNS 正常入口」和「源站 IP」——入口 403 WAF 页 + 源站 200 业务 JSON → WAF 只在边缘，源站裸奔。

## 命令模板
```
# SNI 路由枚举（源站上有哪些 vhost）
for h in host1 host2 ...; do curl -sk --noproxy '*' --resolve $h:443:<SRC_IP> -o /dev/null -w "$h -> %{http_code}:%{size_download}\n" https://$h/; done

# 对照验证（绕 WAF）
curl -sk --noproxy '*' --resolve <API_HOST>:443:<SRC_IP> -X POST https://<API_HOST>/<api_path> -H 'Content-Type: application/json' -d '<json>'
curl -sk --noproxy '*' --resolve <API_HOST>:443:<WAF_IP>  -X POST https://<API_HOST>/<api_path> ...  # 应 403
```

## 关键坑
- 本机记录代理（mitmproxy）与部分边缘组合会 TLS decode error / 000：直连源站务必 --noproxy '*'，流量以命令输出为准记录 evidence。
- 源站默认 vhost 常为统一维护页，全路径 404 —— 别在默认 vhost 上耗目录爆破，价值在 SNI 路由命中的业务 vhost。
- 非标端口（8443）可能是同内容副本而非管理面，先对比响应 hash 再投入。