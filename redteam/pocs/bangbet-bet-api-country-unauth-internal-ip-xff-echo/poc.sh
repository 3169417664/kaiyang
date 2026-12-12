# bet-api.<brand>.tld /api/bet/country 未鉴权内部拓扑回显

## 漏洞本质
国家/城市判定接口把「服务端视角的链路上下文」当业务字段返回，包含：
- `ips.remoteAddr` —— 最前跳网关内网 IP（本例 10.10.3.9，恒定）
- `ips.hostAddress` —— 真正处理请求的后端 Pod 内网 IP（本例 10.10.4.102 / .223 / .41，随副本轮换）
- `ips.X-Forwarded-For` —— 完整链路串，含内网中继跳（本例中间跳 10.10.2.57）
- `casinoIp` / `betIp` —— 直接取客户端 XFF / 出口 IP，可被伪造

## 前置条件
- API 子域可直连源站（AWS ELB，CNAME `*-http-*.elb.amazonaws.com`），不经 Cloudflare；
- 零凭据；
- curl 必须 `--noproxy '*'` + `--resolve` 保持 SNI/Host 与源站 IP 一致。

## 原始请求/响应（实测）
```
GET /api/bet/country HTTP/1.1
Host: bet-api.<brand>.ug
X-Forwarded-For: 203.0.113.9
（curl --resolve bet-api.<brand>.ug:443:<ELB_IP>）
```
```
HTTP/1.1 200
{"country":"IN","city":null,"limit":0,"betIp":" 84.32.22.120","casinoIp":"203.0.113.9",
 "ips":{"Proxy-Client-IP":null,"WL-Proxy-Client-IP":null,
        "X-Forwarded-For":"203.0.113.9, 84.32.22.120, 10.10.2.57",
        "hostAddress":"10.10.4.102","remoteAddr":"10.10.3.9"}}
```
连续 3 次：hostAddress = 10.10.4.102 → 10.10.4.223 → 10.10.4.41，remoteAddr 恒 10.10.3.9。

## 判据
1. HTTP 200 且 body 含 `ips.hostAddress` / `ips.remoteAddr` 的 RFC1918 地址；
2. 多次请求 hostAddress 变化 ⇒ 后端多副本可枚举；
3. 改 XFF 后 `casinoIp` 同步变化 ⇒ XFF 未清洗、可伪造来源 IP。

## 影响与后续打法
- 拿到网关段（10.10.3.0/24）+ Pod 段（10.10.4.0/24）坐标，用于 SSRF 目标挑选、内网横向规划、内部服务端口探测；
- 后端副本数量/调度方式暴露，可估算容量与健康检查行为；
- XFF 伪造可直接试：IP 白名单接口、地域限制（country 字段）、按 IP 限流、风控评分。