# 非预期开放 HTTP 正向代理（:11681）复现手册

## 前置条件
- 能访问公网 `<TARGET_IP>:11681`，无需任何账号 / Token / Cookie / IP 白名单。
- 执行机必须能 `--noproxy '*'` 直连（排除本地代理污染，见文末「失败原因」）。
- 一个可控的公网 IP + 监听端口，用于阴性对照（证明代理真的没打到别处）。

## 0. 端口定位
```bash
nmap -Pn -n -sS --min-rate 400 --max-retries 1 -p- <TARGET_IP>
# 期望：业务 80/443（nginx）之外，出现一个非标端口（样本为 11681）
# 注意：大段 filtered 是安全组丢包，不代表扫描器失效——对 80/443 做一次 syn-ack 对照即可
curl -sS --noproxy '*' -o /dev/null -w '%{http_code}\n' http://<TARGET_IP>:80/
```

## 1. 指纹：免鉴权健康检查 + 版本泄露
```bash
curl -sS --noproxy '*' -i http://<TARGET_IP>:11681/health
# HTTP/1.1 200 OK
# Content-Length: 3
# Content-Type: text/plain; charset=utf-8
#
# OK

curl -sS --noproxy '*' -i http://<TARGET_IP>:11681/version
# HTTP/1.1 200 OK
# Content-Length: 9
#
# 1.11.7-q1
```
判据：`/health` 返回固定短串（OK/healthy）且 `/version` 返回精确版本号，
说明这是一个自带运维端点的自研服务，且路由级无鉴权。

方法面探测（本样本全部 200，说明不是普通静态服务）：
```bash
for m in GET POST PUT DELETE OPTIONS HEAD; do
  curl -sS --noproxy '*' -o /dev/null -w "$m %{http_code} %{size_download}\n" \
    -X $m http://<TARGET_IP>:11681/health
done
```
其余路径（/、/admin、/api、/metrics、/openapi.json …）统一 404 `Not found`(9B)，
说明路由极少，不做管理面猜测的投入。

## 2. 决定性证据：它确实在替别人转发 HTTP
关键点：**`--noproxy ''`（空串）**，不是 `'*'`。
```bash
# 经目标代理取外部站点
curl -sS --noproxy '' -x http://<TARGET_IP>:11681 -i http://example.com/
# HTTP/1.1 200 OK
# Server: cloudflare
# cf-cache-status: HIT
# Age: 5
# Content-Length: 577
#
# <!doctype html>...Example Domain...

# 对照：从执行机直连同一 URL
curl -sS --noproxy '*' -i http://example.com/
```
等价的原始请求（绝对 URI 形态，HTTP/1.1 代理语义）：
```http
GET http://example.com/ HTTP/1.1
Host: example.com
Proxy-Connection: Keep-Alive

```

## 3. 判据：如何确认「出口就是目标机」而不是本地链路
先用回显型服务拿出口身份，再判断归属：
```bash
curl -sS --noproxy '' -x http://<TARGET_IP>:11681 http://<ip-echo-service>/
curl -sS --noproxy '*'  http://<ip-echo-service>/          # 本地直连对照
```
本样本特有的强判据：目标位于中国大陆（阿里云），对**未备案域名**会由网络层返回
ICP 拦截页，而该页面只能由目标侧出口产生：
```http
HTTP/1.1 403 Forbidden
Server: Beaver
Content-Length: 640

<html>...<title>Non-compliance ICP Filing</title>
...src="http://www.aliyun.com/beian/beian-block?id=00000000004910786162"...</html>
```
同一批未备案域从执行机直连均为正常 200/301 → 排除本地干扰，确认流量真的从目标出口出。

## 4. 阴性边界（必须一并测，决定危害定级）
| 目标类型 | 结果 | 结论 |
|---|---|---|
| `CONNECT example.com:443` | `404 Not found` | 不做 TLS 隧道，不能当 HTTPS 代理 |
| `127.0.0.1` / `localhost` | 404，零外连 | 无回环 SSRF |
| `10.0.0.1` 等私网 | 404，零外连 | 无内网 SSRF |
| `169.254.169.254`、`100.100.100.200` | 404，零外连 | 无云元数据读取 |
| `<你的公网IP>.nip.io` / `.sslip.io` | 404，自建监听器零命中 | 解析型绕过无效 |
| 已备案站点 / 公共 API（baidu、httpbin、ip-api…） | 404 | 白名单/黑名单之外的限制存在 |

**定级口径**：成立的是「开放代理（unauthorized open forward proxy）+ 版本/健康信息泄露」，
不是内网 SSRF、不是 RCE。危害表述应落在：匿名借用目标出口 IP、绕过第三方基于 IP 的访问控制、
以目标身份做流量与资金流逻辑验证。
```bash
# 自建阴性对照监听器（在本方公网 IP 上）
python3 -m http.server 80    &
python3 -m http.server 8801  &
# 之后逐条打 <TARGET_IP>:11681 -x 代理到 <本方IP>:80 / :8801，日志应零命中
```

## 5. 稳定性
同批请求间隔 ≥5s 重复两轮，结果一致（同一 URL 返回相同状态码与长度）后再定案；
避免单次偶发把 CDN 缓存/中间层错误页当成代理能力。

## 失败时的常见原因
1. **忘记关本地代理**：执行机存在 `http_proxy/https_proxy` 时，未加 `--noproxy '*'` 会把本地代理的
   回包当成目标行为，直接造成假阳性；反之把 `-x` 与 `--noproxy '*'` 混用会让代理失效造成假阴性。
   先 `env | grep -i proxy` 确认。
2. **用浏览器默认行为发绝对 URI**：多数客户端会把绝对 URI 拆成 Host+路径，必须先确认服务端是否
   真的按代理语义解析（响应里出现第三方 `Server:` 头才算）。
3. **把 ICP/CDN 错误页当成「转发成功」**：错误页只能证明出口位置，必须再取一次真实正文
   （200 + 对方站点特征）才算通用代理。
4. **单点结论**：只用一家外部站点验证，可能撞上缓存或局部网络策略，至少用 2–3 个互不相关域。
5. **端口 filtered 被误读为关闭**：安全组丢包很常见，应以应用层响应为准（参见 kb
   「端口开放判定判据-代理-connect-假成功陷阱」）。

## 去重说明
- `nextjs-image-optimizer-open-proxy-vercel-edge-private-block`：同类「开放代理但私网被拦」，
  但入口是 `/_next/image` 图片优化路由，与本条自研 :11681 服务不是同一组件。
- `假-ssrf-识别-执行机-egress-代理-http_proxy 环境变量导致目标被误判为开放正向代理`：
  是本条的**反面判据**，务必先读再下结论。
- `go-自研代理服务-管理口-代理口-免凭据探测`（negative）：那类实例返回 407 要求认证，
  与本条零鉴权形成对照，可作为「不是所有代理服务都开放」的基线。