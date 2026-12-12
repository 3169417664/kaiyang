# X-Middleware-Rewrite 响应头泄露内网改写目标 —— 判据手册

## 现象
Caddy 前置 + Next/中间件 rewrite 层，对任意匿名请求在响应头回显内部改写目标：

```
HTTP/1.1 404 Not Found
Content-Length: 0
Via: 1.1 Caddy
X-Middleware-Rewrite: http://127.0.0.1:8082/assets
```

- 触发点可以是任意路径（本案 `/assets`），状态码 404、body 0 字节也不影响头泄露。
- OPTIONS 预检同样带该头；返回 `Access-Control-Allow-Headers: *` / `Access-Control-Allow-Methods: *`，
  但**没有 `Access-Control-Allow-Origin`** → CORS 并未真正放开。
- 集群多节点同镜像时，同网段相邻 IP 同端口返回完全相同的头。

## 复现
```bash
UA="$ARTEX_UA"          # 统一 UA
T=http://<IP>:<PORT>    # 直连，必须绕代理

# 1) 定性：只看头
curl -sS -D - -o /dev/null --noproxy '*' -A "$UA" "$T/assets"

# 2) 预检 + CORS 判据
curl -sS -D - -o /dev/null --noproxy '*' -X OPTIONS \
  -H 'Origin: https://evil.example' -H 'Access-Control-Request-Method: PUT' "$T/assets"

# 3) 集群确认
for ip in <IP1> <IP2> <IP3>; do
  curl -sS -D - -o /dev/null --noproxy '*' -A "$UA" "http://$ip:<PORT>/assets" | grep -i x-middleware-rewrite
done
```

## 关键判据：能不能转向？—— 头矩阵证否
```
headers = [
  'Host: evil.example.com',
  'X-Forwarded-Host: 169.254.169.254',
  'Forwarded: host=evil.example.com',
  'X-Original-Host: 10.0.0.1',
  'X-Forwarded-Proto: https',
  'X-Forwarded-Port: 80',
  'X-Real-IP: 127.0.0.1',
]
```
逐条重放，读回 `X-Middleware-Rewrite`：
- 值**恒为同一内网 host:port**（本案恒 `http://127.0.0.1:8082/assets`）→ 改写目标由服务端配置/请求路径决定，
  **不构成可转向的 rewrite SSRF**，只记信息泄露。
- 值随某个头变化 → 才继续往下打 SSRF。

路径形态同样试一发：
```
curl -sS -D - -o /dev/null --noproxy '*' --path-as-is "$T/assets/..%2f..%2fetc%2fpasswd"
```
统一 404 / 0B → 未读到内网内容，不升级。

## 结论
- 成立：低危信息泄露 —— 暴露内部应用/资产网关的监听地址、端口、路径前缀与中间件改写层的存在，
  可作为内网横向、端口猜解、路由测绘的坐标输入。
- 不成立：rewrite SSRF（头矩阵恒定）、CORS 通配（无 ACAO）。

## 常见误判
| 现象 | 原因 |
|---|---|
| 拿不到该头 / 502 / 0B | 走了平台或系统代理，未 `--noproxy '*'` |
| 只有 OPTIONS 有头 | 触发条件写在报告里即可，仍可定性 |
| 直接判成 SSRF | 未做头矩阵对照，属误报 |