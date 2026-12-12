# CF Tunnel 530 期间用 FOFA 证书溯源找到无反直连的活源站（与生产同库）

## 前置条件
- 目标主域名经 Cloudflare（或 CF Tunnel）部署，边缘当前 530 / error code: 1033（隧道挂）或正常。
- 需要能查 FOFA（`cert="目标域"` / `domain="目标域"`）。
- 本机 curl 前先 unset 坏代理（`curl --noproxy '*'`），否则 Host 分流会制造假命中。

## 溯源步骤
1. `FOFA: cert="hema.beer"` → 命中三台非 CF IP（同一张 Let's Encrypt 证书，CN=hema.beer，serial 60035717561083642257858654253）。
2. 逐台定性（443 直连，SNI=域名或裸 IP）：
   - 177.201.225.169:443（仅开 443）→ 活源站：
     - `curl -sk https://177.201.225.169/`（任意 Host/裸 IP）→ 200 完整前端 HTML（title=河马 - AI API Gateway，favicon /static/brand/hema-b1e090d06825.png）→ **无反直连、无 Host 白名单**
     - `curl -sk https://177.201.225.169/health` → 200 `{"status":"ok"}`（gin 健康路由）
     - `curl -sk https://177.201.225.169/api/v1/auth/me -H "Authorization: Bearer <jwt>"` → 200，user_id、balance 与 CF 线上实时同步 → **与主站共享数据库，是生产实例**
     - `curl -sk -X POST https://177.201.225.169/v1/chat/completions -H "Authorization: Bearer sk-...（付费key）" -d '{"model":"..."}'` → 200 真实上游输出 + usage 计费
   - 149.88.94.140:443 → nginx 全部 502（反代活着、后端死，旧源站/中转）
   - 43.160.196.234:443 → TLS 握手可完成但 HTTP 层 RST（curl 000/PROTOCOL_ERROR，有反直连黑名单）；80 口 Host=域名 → 301 https://域名/；另有面板机旁站。
3. 结论：源站直连面完全敞开，可绕过 CF 全部 WAF/限流直接打应用层。

## 判据
- 同库判据：直连 IP 上 `/api/v1/auth/me` 带 JWT 的 balance 与 CF 主站实时一致（如 balance=6.99964889 且 last_active_at 同步更新）→ 生产实例而非镜像。
- 反直连判据：任意 Host / 裸 IP 直连 443 返回 200 前端 = 无防护；TLS 成功但 HTTP 000/PROTOCOL_ERROR = 请求层黑名单（别浪费时间）。

## 失败常见原因
- 本机代理按 Host 分流 → 假 200（必须 --noproxy '*' 复核）。
- 证书更换 / 源站加了 Host 白名单 → 直连 200 消失，该通道即失效。
- FOFA 4343 端口记录探测 000 = 已关或过滤，不代表活服务。

## 存档
/opt/artex/data/tasks/17/（jwt.txt / paidkey2.txt 凭据直连验证；凭据已脱敏）。