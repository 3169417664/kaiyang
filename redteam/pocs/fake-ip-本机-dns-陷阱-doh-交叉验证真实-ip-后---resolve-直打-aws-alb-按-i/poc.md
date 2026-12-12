# fake-ip DNS 陷阱与 ALB 封禁识别（ARTEX 测试机实测）

## 1. 本机 DNS 是 fake-ip（198.18.0.0/15），不要信
- 现象：`dscacheutil -q host -a name play.peakplay.com` → 198.18.1.223。所有 curl/nslookup 默认打到一个透明代理/黑洞，回显完全不可信（本次假 IP 回的是 awselb 风格 403，极易误判为"目标封禁"）。
- 正确动作：先用 DoH 双源交叉验证再打：
  ```
  curl -s -H 'accept: application/dns-json' 'https://cloudflare-dns.com/dns-query?name=<域>&type=A'
  curl -s 'https://dns.google/resolve?name=<域>&type=A'
  ```
- 两个源一致后直打真实 IP：`curl --resolve <域>:443:<真实IP> https://<域>/...`
- 注意：环境变量里有 http_proxy/https_proxy 时 curl 走 CONNECT，域名由代理解析，`--resolve` 不生效；要绕代理用 `--noproxy '*'`（本机直连出口）或换代理节点对比。

## 2. AWS ALB 封禁的指纹与判别
- 指纹：全路径统一 `HTTP/2 403`，`server: awselb/2.0`，118 字节固定 HTML（"403 Forbidden"页面），随机路径与真实路径同响应 → 是 ALB/WAF 层按来源 IP 拒绝，不是路径不存在。
- 判别步骤：①单点请求看状态码 → ②换代理节点（同一请求）→ ③静默 3 分钟复测。本次 12 节点 + WebFetch 侧信道 + 本机直连三者全 403 且静默后不变 = 持久 per-IP/ASN 封禁，不是 5 分钟速率窗口。
- 平台抓包里同一 URL 的响应按时间在 200/403 交替 = 代理池逐 IP 被封的典型过程，见到这个模式就该收手降速。
- 缓解：等待解封/换出口服务商/换国家节点；VPS 出口若未登记则 vps_exec 不可用，提前登记。

## 3. 判定纪律
假 IP 上的 403 ≠ 目标行为。任何"目标拒绝我"的结论必须先确认自己解析到的 IP 是真实的（DoH 交叉验证），否则结论作废。