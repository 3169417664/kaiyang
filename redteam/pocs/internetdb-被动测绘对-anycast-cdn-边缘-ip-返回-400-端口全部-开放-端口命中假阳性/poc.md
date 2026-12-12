# 结论

对裸 IP 做"网络层服务面补测"前，先判它是**共享 anycast/CDN 边缘**还是**目标自有源站**。若是前者：
- 全端口扫描只会命中边缘的端口（通常是 CDN 自己的 80/443/8xxx/9xxx 服务面），摸不到目标的 6379/3306/9200；
- 被动测绘（Shodan InternetDB / FOFA / Quake 的并集数据）会把不同地点命中不同后端的端口合并，造成"400+ 端口全开"的假象；
- 此时对 1433/9200/5672/15672/50070 等做协议指纹，拿到的也是边缘/中间盒响应，与目标数据面无关，且可能触碰第三方基础设施（授权风险）。

# 本案实测

| 项 | 140.150.9.217 | 140.150.9.218 |
|---|---|---|
| ipinfo | AS54994 Meteverse Limited, anycast:true | 同 |
| ip-api | AS21859 Zenlayer Inc | 同 |
| PTR | 空 | 空 |
| 在范围域名解析 | 无 | 无 |
| 一手响应头 | Server: cloudflare, Cf-Ray, Set-Cookie __cf_bm Domain=wodoap.com, X-Tag v7.6.1, X-Px ... PS-000-01haU38HKG(origin) | Server: AliyunOSS, X-Oss-Meta-Version v7.6.71, X-Oss-Object-Type Normal |
| InternetDB ports | 400+（含 111/1433/5672/9200/15672/50070） | 400+（同型） |
| InternetDB cpes | f5:nginx, cloudflare:cloudflare | f5:nginx |

# 判据清单

1. 归属：anycast:true + hosting/CDN ASN + 无 PTR + 无在范围域名解析到它 → 高度疑似共享边缘。
2. 被动端口：数量 >200 或横跨互不相关服务族 → 假阳性，不要报"暴露服务"。
3. 一手回显：Server / cookie domain / X-Oss-* / X-Px/Via 边缘链 / Cf-Ray 定边缘归属。
4. 记录代理的副作用：若走 TLS-MITM 记录代理，CONNECT 后 Host 与 authority 不一致会被 RST（curl rc=56），因此做不了 vhost 探测；但这也说明此前所有"直连 HTTPS"其实都经过代理，响应头里的边缘链来自 IP 侧而非代理。
5. 只有**直连 + 单端口协议握手拿到稳定真实 banner**，才记为暴露服务。