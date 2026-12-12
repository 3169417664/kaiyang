## 陷阱
KB「mihomo-sniffer-sni-host重路由污染vhost测试的绕过」附带判定只写了「SNI=IP 字面量按 IP 直连安全」。2026-11-03 复核发现 HTTP 明文层的 Host 头同样被 sniffer 嗅探，**IP 字面量 Host 也不例外**：
- curl 直打（不分片）`curl -H "Host: 127.0.0.1" http://166.75.91.5/` → 502/0B（sniffer 嗅到 Host:127.0.0.1 按它路由 → 回环无服务 → mihomo 回 502 空响应）
- 同请求用 TCP 分片（首包仅请求行）→ 源站真实响应 200/363B（nginx 静态文件，ETag "6a2db226-8a"、Last-Modified 存在）

## 危害
后续 worker 若用普通通道（curl/requests）对 IP 字面量 Host 或非授权域名 Host 做可达性判定，502 会被误读成「端口关闭/服务不存在」——**假阴性陷阱**。判定服务不存在前必须先分片或走 SNI 借道。

## 唯一绕法（2026-11-03 实测有效）
1. 80 明文：TCP 分片，`sendall("GET / HTTP/1.1\r\n")` → sleep(0.3) → `sendall("Host: <候选>\r\n...\r\n")`，sniffer 只嗅连接首包，首包无 Host 行即不重路由
2. 443：SNI 固定授权目标域名借道（ClientHello SNI 按授权域路由落回同一源站），HTTP Host 头换成候选
3. 通道可信性判据：对照组 Host:授权域名 必须回目标站真实内容指纹；且 502/0B 出现即说明嗅探仍在活动（分片失效），不得采信该批结果

## 复核样本（166.75.91.5 宝塔 vhost 审计）
- default 基线：Host=随机不存在域 → 404/747B（chunked，解码 372B）应用层页 `<!-- 程序TG：ouyangdehua -->` 404 - Not Found
- 宝塔字面量 phpmyadmin/pma/mysql/bt/localhost/sql/db × 双通道 → 全部与 default sha256 逐字节同型 = 无隐藏 server 块
- Host:127.0.0.1(80 分片) → 200/363B 唯一新分型 = 隐藏 server 块（宝塔默认站点占位页，root 静态、无 PHP、listen 80 only：443 借道同 Host 回 default 同型）