# 生产站匿名下发已过期官方客服域 → iframe 客服入口可被抢注接管

## 前置条件
- 目标站可达（443），无需任何账号/Cookie/Token。
- 能出网 443/53/43（DNS、WHOIS 43 端口、HTTPS）。
- 若业务接口在 `/svc` 加密网关后（808Pay/988Pay 同系），需要一个复刻前端 ECDH(P-256)+AES-256-GCM+HMAC-SHA256 信封的客户端（库内 id=39499 `988pay-988pay.com-系-前端加密-api-逆向...` 的 api988.js；`GET /key/v3/get` 可取公开服务器 JWK，不是凭据）。
- **本机有 TUN/系统/企业代理时，whois、curl 一律直连**：python socket 天然直连；curl 加 `--noproxy '*'`；否则代理会代答 DNS/WHOIS，出假阴性/假阳性。
- 只读取证，不要真的去注册候选域名、不要改任何 DNS。

## Step 1 · 找出配置接口下发的“绝对 URL 主机”
本系入口（匿名，经 /svc 加密信封）：

```bash
# 用库内 api988.js（改 HOST 为自己的目标）
HOST=https://p.yichuanguandao.com
node api988.js GET /api/v1/mms/home/customerService2
```

判据 —— 响应里出现一个由服务端指定的第三方绝对 URL 作为客服入口：

```json
{"code":0,"msg":"操作成功","data":[{"url":"https://m.zgkjdb.com/home/index?code=<goflyCode>","name":"在线客服①"}]}
```

同族 `/api/v1/mms/home/customerService`（无 2）返回 `data:null`，可作阴性对照，说明 `customerService2` 是当前生效配置项。两次调用结果应完全一致（不是随机/兜底值）。

> 泛化：任何 `.../home/config`、`carouselConfig`、`app/version/queryVersion` 之类“前端要用的运营配置”接口，都应抽出其中的绝对 URL 主机逐个判注册状态。

## Step 2 · 注册状态三源判定（核心判据）
根域与业务子域都要判。三源必须互相印证：**注册局权威库无该对象 + RDAP 404 + 全类型 NXDOMAIN**，且不能是 `clientHold` / `redemptionPeriod` / `pendingDelete` 这类“暂停/赎回中不可注册”状态。

```bash
# 2.1 Verisign 注册局 WHOIS（com/net 权威；`=` 前缀 = 精确匹配，避免模糊命中的截断页）
python3 - <<'EOF'
import socket
s = socket.create_connection(("whois.verisign-grs.com", 43), 10)
s.sendall(b"=zgkjdb.com\r\n")
buf = b""
while True:
    c = s.recv(4096)
    if not c: break
    buf += c
print(buf.decode("utf-8", "replace"))
EOF
# 期望：No match for "ZGKJDB.COM".
#       >>> Last update of whois database: 2026-11-19T05:44:41Z
# 若出现 Registrar: / Domain Status: clientHold|redemptionPeriod → 不可注册，判否（但仍是“服务中断”事实）。

# 2.2 RDAP 交叉验证（应与 whois 一致）
curl -sS --noproxy '*' -D - -o /dev/null https://rdap.verisign.com/com/v1/domain/zgkjdb.com
# 期望：HTTP/1.1 404 Not Found / Content-Type: application/rdap+json
#   200 + status:[...] → 已注册；看 status 是否 clientHold/redemptionPeriod

# 2.3 DNS：根域与业务子域都查，全类型
curl -sS --noproxy '*' 'https://dns.google/resolve?name=zgkjdb.com&type=NS'
curl -sS --noproxy '*' -H 'accept: application/dns-json' \
     'https://cloudflare-dns.com/dns-query?name=m.zgkjdb.com&type=A'
nslookup -type=NS  zgkjdb.com 8.8.8.8
nslookup -type=A   zgkjdb.com 223.5.5.5
# 期望：{"Status":3,...} = NXDOMAIN，Authority 落到 com. 根 SOA
# 注意：NOERROR + 0.0.0.0（如 Azure cloudapp.net）≠ 可接管，见库内 provider 归类矩阵条目。
```

## Step 3 · 证明它是“现役官方域”而非笔误/测试域
证书透明度日志是最硬的证据（业务子域被真实签发过证书说明线上部署过）：

```bash
curl -sS --noproxy '*' 'https://crt.sh/?q=%25.zgkjdb.com&output=json' | python3 -m json.tool | head -n 80
# 期望：CN=m.zgkjdb.com（Let's Encrypt R12，not_before 2025-11-06T07:27:58）
#       CN=ws.zgkjdb.com（Let's Encrypt R13，not_before 2025-11-06T07:26:05）
# 两证书 2 分钟内同时签发 = H5 页面 + IM WebSocket 双域同批部署，是官方客服域。
```

配套的旁证：对 `m./www./chat./home./ws.<DOMAIN>` 逐个 HTTPS 探测应全部 curl(28) 解析失败、remote_ip 为空（域已无 A/AAAA）。

## Step 4 · 证明前端无白名单（抢注后内容会真的被展示）
```bash
# 资源名 hash 随构建变化，先从首页 HTML 取真实文件名，不要写死
curl -sS --noproxy '*' https://p.yichuanguandao.com/ | grep -oE 'assets/[A-Za-z0-9_.-]+\.js' | head -50
curl -sS --noproxy '*' https://p.yichuanguandao.com/assets/ChatOutUrl-<hash>.js
curl -sS --noproxy '*' https://p.yichuanguandao.com/assets/OldService-<hash>.js
```
判据（命中这三段即闭环）：
```js
// 取数：客服入口列表直接来自匿名接口
hpCsApiToOldServiceList(){ return http$1().get({url:"/api/v1/mms/home/customerService2"}) }
// 路由：把 url 原样带进页面参数
u.push({name:"PlChatOutUrlPage", query:{url:t, title:a}})
// 渲染：url 直接做 iframe src，未校验 origin/域名
ChatOutUrl: () => [o.value ? (s(), m("iframe",{key:0, src:o.value, width:"100%", height:"100%"}...)) : e("",!0)]
```

## 结论写法（影响定性）
- 事实链：`权威注册库 No match/可注册` + `生产接口匿名持续下发该域` + `前端无条件 iframe 渲染`。
- 影响：抢注方可在官方 App/站内以「在线客服」身份投放任意页面 → 收集账号口令/手机号/短信验证码/充值地址；同时 `ws.` 子域若一并抢注，可接管 IM WebSocket 坐席通道，直接冒充客服对话。
- 定级：high（供应链/钓鱼面，非直接 getshell）；若已在真域上留有会话 cookie 且域可注册，可上调。

## 失败/假阴性常见原因
1. **代理污染**：whois/DNS 走代理会返回代理结果；一律直连（`--noproxy '*'`、socket 直连 43）。
2. **WHOIS 模糊命中**：不加 `=` 前缀时 Verisign 可能返回相似域名页，看起来像“已注册”；必须精确匹配 + 二次查询比对 `Last update of whois database` 时间。
3. **把暂停状态当可注册**：`clientHold`/`redemptionPeriod`/`pendingDelete` 都在 whois 里有对象（RDAP 200），不可抢注，只能报“服务中断”。
4. **NXDOMAIN 单独不足以定论**：只说明无解析，必须配合注册局层判定；父域仍有委派但子记录缺失 ≠ 可接管。
5. **crt.sh 限流/超时**：重试或用 `?q=%.DOMAIN&exclude=expired`，也可换 censys/证书日志；不要把 crt.sh 失败当成“该域从未服役”。
6. **/svc 信封未复刻**：直接裸 GET `customerService2` 会被拒或返回加密体，误判接口不存在；须先走 `/key/v3/get` → ECDH → AES-GCM → HMAC。
7. **前端 hash 写死**：`ChatOutUrl-<hash>.js` 名字随构建变，必须先从 index HTML 动态取。