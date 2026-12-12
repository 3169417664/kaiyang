# 平台出站代理下 Host 头测试的正确姿势（task#220 实测）

## 问题
ARTEX 执行机环境变量带 http_proxy=http://artex:***@127.0.0.1:8788。对明文 HTTP 目标使用 `curl -H 'Host: 127.0.0.1' http://IP/path` 时，curl 走 absolute-form 请求行，代理会按 URL/Host 二次分流（改写成它自己的 Host），到达源站时 Host 已不是 127.0.0.1。

实测假阴性：
- `curl --noproxy '*' -H 'Host: 127.0.0.1' http://38.255.16.197/nginx_status` → **连接超时**（走 --noproxy 直接出网被墙）
- `curl -H 'Host: 127.0.0.1' http://38.255.16.197/nginx_status`（走代理）→ **404/146B**，Host 被改写
- 同一路径 `curl -p`（强制 CONNECT 隧道）→ **200 / text/plain / 112B**，正文 `Active connections: 1 / 127684 127684 219005`

## 正确做法
### 方案 A：curl -p（最快）
```bash
curl -p -sS -m 12 -D - "http://38.255.16.197/nginx_status" -H 'Host: 127.0.0.1'
```
`-p/--proxytunnel` 强制 CONNECT，代理只透传字节，不改写 Host。

### 方案 B：自写 socket（需要 SNI≠Host 或自定义头时）
```python
import socket, ssl, base64
PROXY=("127.0.0.1",8788)
AUTH="Basic "+base64.b64encode(b"artex:<proxy-pass>").decode()
def tunnel(ip,port):
    s=socket.create_connection(PROXY,timeout=10)
    s.sendall(f"CONNECT {ip}:{port} HTTP/1.1\r\nHost: {ip}:{port}\r\nProxy-Authorization: {AUTH}\r\n\r\n".encode())
    buf=b""
    while b"\r\n\r\n" not in buf: buf+=s.recv(4096)
    assert b" 200 " in buf.split(b"\r\n")[0], buf[:100]
    return s
# HTTPS：再 wrap_socket(server_hostname=SNI)，请求里 Host 头可自由指定
```

## 判据
同一路径三种走法必须能区分：
- 直接 `--noproxy '*'` → 超时 = 出网被阻断，不说明目标状态
- 走代理不改 Host → 可能是代理改写后的结果
- `-p` CONNECT 隧道 → 真实源站响应（本轮唯一有效信道）

## 附带结论（38.255.16.197）
- :80 默认 server block：Host 127.0.0.1/localhost → 138B nginx 404 页；Host hwaitool.net → 917B 宝塔「恭喜，站点创建成功！」默认页；ETag 分别 "69562c38-8a" / "6a460899-395"，逐字节稳定。
- /nginx_status 仅 GET/HEAD（200），POST/PUT/DELETE/OPTIONS/PATCH 全 405；默认站无 PHP（/index.php、/phpinfo.php、/.user.ini 全 404）、无面板（/pma/、/phpmyadmin/ 404）、穿越 /..%2f..%2f..%2fetc/passwd → 400。
- 结论：纯连接计数信息泄露，不构成执行权限入口。