# 宝塔面板 8888 明文 HTTP 管理面公网暴露取证（安全入口启用态）

## 0. 一句话
目标主机 24 个常见运维/数据端口里唯一开放的是 8888，跑的是**明文 HTTP** 的宝塔面板（BT-Panel），
安全入口（entrance）已启用 —— 任意路径都返回同一份 nginx 原生 `404 / Content-Length: 146`，
并下发 `<32位hex>=` 的空值会话 Cookie。匿名者取不到登录页、站点列表、数据库列表或内网信息，
故本事实定级 low（仅"管理面暴露"）；若在其它信道拿到 entrance，可直接复用本指纹跳登录页做弱凭据验证。

## 1. 前置条件
- 执行机能直连目标，全程 `curl --noproxy '*'` / 关掉环境代理（走代理会得到假阴性，这是本族最常见的坑）。
- 零账号、零凭据、零登录；全程只做 TCP connect 与只读 GET，不发业务字节、不做任何写操作。
- 适用：宝塔面板默认 8888（及其它非标管理口），安全入口启用态（最常见）。
- 不适用 / 需换判据：面板已绑域名或前置 CDN/反代（按 vhost 与证书链判）、端口非明文。

## 2. 复现步骤

### 2.1 端口面：单工具"全超时"不能直接当阴性

等价脚本（每端口 1 次 connect_ex、3s 超时、串行 0.4s、不发字节）：

```python
import socket, time, json
PORTS = [8888,8889,8000,8001,8081,8082,8443,9000,9001,9090,9200,5000,5601,6443,
         7001,10000,11211,15672,2375,2376,27017,10250,21,2083]
out = {}
for p in PORTS:
    s = socket.socket(); s.settimeout(3); t = time.time()
    rc = s.connect_ex(("<IP>", p))
    out[p] = {"rc": rc, "ms": round((time.time()-t)*1000, 1)}
    s.close(); time.sleep(0.4)
print(json.dumps(out, indent=1))
```

本环境结果：只有 `8888 rc=0 / 257.5ms`；其余 23 个端口 `rc=11`（EAGAIN）且**整齐卡在 3002~3020ms**。
这种"整齐超时"往往是执行链路中间设备丢包/拒绝的形态，不能读成"端口关闭"。

必须换一款成熟工具复核，并**带阳性对照**：

```bash
naabu -host <IP> -p 8888,8889,8000,8001,8081,8082,8443,9000,9001,9090,9200,5000,5601,6443,7001,10000,11211,15672,2375,2376,27017,10250,21,2083 -rate 15 -timeout 3000 -retries 1
# → 仅输出 <IP>:8888

naabu -host <IP> -p 8888,8889,8000,8001,8081,8082,8443,9000,9001,9090,9200,5000,5601,6443,7001,10000,11211,15672,2375,2376,27017,10250,21,2083,22,80,443 -rate 15 -timeout 3000 -retries 1
# 阳性对照 → 输出 8888/443/22/80 四条，证明工具在本链路不丢真开放端口，前面的"阴性"才可信
```

### 2.2 面板指纹（明文形态）

```bash
curl -sS --noproxy '*' -m 8 -D - -o body "http://<IP>:8888/"
```

```
HTTP/1.1 404 Not Found
Content-Type: text/html
Content-Length: 146
Server: nginx
Set-Cookie: <32位hex>=; Expires=Thu, 01 Jan 1970 00:00:00 GMT; Max-Age=0; Path=/
```

三条同时成立即判宝塔面板（安全入口启用态）：
1. `Server: nginx` + `Content-Length: 146` 的 nginx 原生 404；
2. `Set-Cookie: <32位hex>=` 空值 + `Max-Age=0`，且该 32hex **跨请求恒定**（本例 30s 内 5 次请求完全一致）；明文形态不带 `_ssl` 后缀（HTTPS 形态才是 `<hex>_ssl=`）；
3. 所有常规路径响应逐字节相同（见下）。

### 2.3 安全入口判据：20+ 条路径全同

```bash
for p in / /login /login.html /bt /panel /admin /manage /vcode /config /api /site \
         /database /ssl /favicon.ico /robots.txt /static/ /static/img/ /static/css/panel.css \
         /check_panel /install /soft /v2/ /index.php; do
  curl -sS --noproxy '*' -m 8 -o "z_$(echo "$p" | tr '/' '_').bin" \
       -w "$p %{http_code} %{size_download}\n" "http://<IP>:8888$p"
  sleep 1.2
done
md5sum z_*.bin
```

判据：全部 `404 | 146 bytes | 无 redirect`，且所有响应体 md5 相同（本例
`8eec510e57f5f732fd2cce73df7b73ef`）⇒ 安全入口已启用，匿名不可达登录页。
反向验证也做不出分支：回放同一 Cookie、改 Host 为 `<IP>:8888`、畸形 HTTP/1.0 裸请求、
`POST /login` 空 JSON —— 本例四种均仍返回同一 404/146B。

### 2.4 阴性对照：排除"业务 nginx 的附加端口"

同参数打 :80 并伪造 Host：

```bash
curl -sS --noproxy '*' -m 8 -H 'Host: 127.0.0.1' -D - -o ctl "http://<IP>/"
```

本例：
```
HTTP/1.1 200 OK
Content-Length: 138
ETag: "6ace215b-8a"
Last-Modified: Tue, 13 Oct 2026 12:17:31 GMT
（无 Set-Cookie）
```
md5 = `7389d931c86b3d7bb6b8af46d8c4172b`。
字节数、md5、有无 ETag、有无 Cookie **四项全不同** ⇒ 8888 是独立监听的管理面，
不是 :80 同一 default vhost 的附加端口。

### 2.5 明文 / HTTPS 形态判定（决定用哪套判据）

```bash
curl -sk --noproxy '*' -m 8 -o /dev/null -w 'https=%{http_code}\n' "https://<IP>:8888/"
# → curl: (35) TLS connect error: error:0A00010B:SSL routines::wrong version number；code=000
openssl s_client -connect <IP>:8888 -servername <IP> </dev/null 2>&1 | head -5
# → packet length too long / no peer certificate available
```

结论：该端口是明文 HTTP。**证书链自证（O=宝塔面板/CN=堡塔）在这一步不适用**，
不要因为 `openssl` 握手失败就判"不是宝塔 / 端口不通"。

## 3. 判据矩阵（速查）

| 观测 | 含义 |
|---|---|
| 404 / 146B / `Server: nginx` / `<32hex>=` 空 Cookie | 宝塔面板，安全入口启用态（本条命中） |
| 20+ 条路径状态码/字节数/md5 全相同 | 安全入口已启用，匿名不可达登录页 |
| 某条路径出现 200 登录表单 / `<title>宝塔面板</title>` | 安全入口未启用或已泄露 → 升级为口令面验证 |
| HTTPS 打同端口报 `wrong version number` | 明文 HTTP，证书判据失效，改 Cookie+404 合判 |
| 404 但字节数/正文与 146B nginx 原生页不同 | 可能不是宝塔（自定义 404 / WAF / 反代），再取其它指纹 |
| `HEAD /` 返回全大写 `404 NOT FOUND` + `text/plain` + `Content-Length: 0` | 与 GET 不一致，提示前置可能还有一层非 nginx 设备（本例未查清，别当唯一判据） |
| TCP connect 全端口整齐超时（rc=11 / 3s 边界） | 先怀疑执行链路，换工具 + 阳性对照，不要直接写"端口关闭" |

## 4. 常见误判与失败原因
1. **走了代理**：TLS EOF / 连接被拒 / 响应被改写 → 假阴性。必须 `--noproxy '*'`。
2. **只跑一次 nmap/naabu 就下结论**：本族漏报常见，必须带阳性对照（混入已知开放的 22/80/443）。
3. **把 404 当"面板不存在"**：宝塔安全入口启用时就是全网同形 404，这恰恰是"已启用"的证据。
4. **用 HTTPS 打开明文端口后写"端口挂了"**：`wrong version number` 只是形态错配。
5. **用 HEAD 结果下结论**：本例 HEAD 与 GET 形态不一致，以 GET 为准。
6. **枚举 8 位随机 entrance / 提交面板口令**：属字典式凭据动作，明确禁止；无 entrance 就停手。

## 5. 定级与后续升级路径
- 定级 low：只有"管理面暴露"这一事实；安全入口启用 + 未取得 entrance + 未取得任何凭据/数据。
- 若从其它信道（站点 500 页泄露的 `webroot=/www/wwwroot/<站点>` 宝塔标准布局、JS、git 泄露、面板入口规律）
  拿到 entrance 路径，可直接复用本指纹跳登录页做**弱凭据验证**（≤50 次/入口、≤5 分钟），
  届时按实际取得的面板权限升 high/critical。
- 同主机若同时暴露 21（Pure-FTPd）、3306 等，按 kb#220 等对应判据另测。

## 6. 与既有条目的关系
- **kb#27472**：宝塔面板 **HTTPS** 形态（自签证书链 `O=宝塔面板/CN=堡塔` 自证 + `<hex>_ssl` Cookie + 17 路径 404/146B）。
  本条是**明文 HTTP** 分支：证书判据不适用，身份改由无 `_ssl` 后缀的 32hex 空值 Cookie + nginx 原生 404 合判。两条互补，不要混用。
- **kb#220**：同族 Pure-FTPd 口令面判据（存在/不存在用户同一条 530，只有 230 算通）。