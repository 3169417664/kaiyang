### 原始请求/响应（2026-11-12，直连 185.255.9.194:443）

简单请求：
```
GET / HTTP/1.1
Host: infbip.ecuabet.com
Origin: https://evil.example.com
User-Agent: curl/8.5.0
Connection: close
```
```
HTTP/1.1 404 Not Found
access-control-allow-origin: https://evil.example.com
access-control-allow-credentials: true
access-control-expose-headers: Set-Cookie
```

预检：
```
OPTIONS / HTTP/1.1
Host: infbip.ecuabet.com
Origin: https://evil.example.com
Access-Control-Request-Method: POST
Access-Control-Request-Headers: authorization,content-type
Connection: close
```
```
HTTP/1.1 200 OK
access-control-allow-origin: https://evil.example.com
access-control-allow-methods: POST
access-control-allow-headers: authorization, content-type
access-control-allow-credentials: true
```

null 源：
```
GET / HTTP/1.1
Host: infbip.ecuabet.com
Origin: null
Connection: close
```
```
HTTP/1.1 404 Not Found
access-control-allow-origin: null
access-control-allow-credentials: true
```

无 Origin 基线：
```
HTTP/1.1 ...
access-control-allow-origin: *
access-control-allow-methods: GET,POST,PUT,PATCH,DELETE,COPY,HEAD,OPTIONS,LINK,UNLINK,PURGE
```

### 复现脚本
```bash
#!/usr/bin/env bash
# 用法: ./poc.sh <tracking-host> <ip>
HOST="${1:-infbip.ecuabet.com}"; IP="${2:-185.255.9.194}"
C="curl -sk --noproxy '*' --http1.1 --resolve $HOST:443:$IP"

echo "== 1) 简单请求 Origin 反射 =="
$C -D - -o /dev/null "https://$HOST/" -H 'Origin: https://evil.example.com' \
  | grep -i '^access-control-'

echo "== 2) 预检放行 =="
$C -D - -o /dev/null -X OPTIONS "https://$HOST/" \
  -H 'Origin: https://evil.example.com' \
  -H 'Access-Control-Request-Method: POST' \
  -H 'Access-Control-Request-Headers: authorization,content-type' \
  | grep -i '^access-control-'

echo "== 3) Origin: null =="
$C -D - -o /dev/null "https://$HOST/" -H 'Origin: null' \
  | grep -i '^access-control-'

echo "== 4) 无 Origin 基线 =="
$C -D - -o /dev/null "https://$HOST/" | grep -i '^access-control-'
```

### 背景与结论
- infbip.ecuabet.com 是 Infobip 托管的品牌化短链/跟踪域（CNAME branded.xqa.im → 185.255.9.194），响应由 Infobip 边缘统一添加 CORS 头。
- 三条判据全中，CORS 配置缺陷成立；但该域未观察到任何 Set-Cookie、登录或业务接口，404 为默认响应，跨源可读取的数据近乎为零 → low。
- 复用价值：同一 Infobip 租户下的其它品牌跟踪域（`<brand>.xqa.im` 或自建 CNAME）大概率共享同一套边缘配置，可批量一把梭定性；若某域名被挪用为带登录态的落地页/API，缺陷立刻升级为可跨源读取会话。
- 注意 `access-control-allow-origin: *` 与反射是两回事：前者是中间件默认值，判定必须带 Origin 看回显。