# 旧 IIS/ASP.NET 彩票站群后台：302 Location 逐字拼接请求 Host（反射成立，可兑现性已证否）

## 一句话结论

未鉴权的 `POST /ReportNew/BetZcView`（空体）、`GET /Member/Info`、`GET /IntimeSheet/Index` 返回 302 时，
`Location` 的 scheme+authority 是 `"https://"` + **请求 Host 头原值** + path 的裸字符串拼接
（大小写逐字保留、任意端口照拼、同级租户 vhost 直接替换 authority，而 TLS SNI 全程不变）。

反射行为**成立**；但**不可兑现**：
1. IIS 站点绑定只放行已预注册的租户主机名，任何外部域名在进应用前就被 404/1231B 挡掉（7 种绑定绕过全零命中）；
2. 本构建**不存在**发信 / 重置 / 注册流程，Host 投毒无落点；
3. `ReturnUrl` 在登录错误分支零反射，开放跳转也不成立。

⇒ 定 **low**，后续同类构建不要再在这条路上投入预算（除非站点绑定配成了 `*`，见下文「什么时候反而能升级」）。

## 指纹（先确认是同一类栈）

- `Server: Microsoft-IIS/10.0`，ASP.NET MVC（WebForms 混合）彩票/博彩站群管理后台
- 未鉴权请求被 302 到 `/Member/Index?ReturnUrl=<原路径>`，`Content-Length: 0`
- 可用的无鉴权触发点（任一即可）：
  - `POST /ReportNew/BetZcView`（空 body）
  - `GET /Member/Info`
  - `GET /IntimeSheet/Index`

## 前置条件

1. **直连源站**，SNI 与 Host 必须解耦：`curl --resolve <VHOST>:443:<IP>` + `-H "Host: ..."`。
   本机能被本地 TUN/代理接管时，`--resolve` 会失效，必须 `--noproxy "*"` 或改用裸 TLS + Host。
2. 本机出口对该 IP 无 GEO 拦截（否则返回 `000`），必要时换出口。
3. 送进应用的 `Host` 必须是该 IIS 站点**已绑定**的租户域名之一，否则在应用之前就被 404/1231B 挡掉——这不是漏洞失败，这是闸门。
4. IP 会变（同一 vhost 可能隔天换源站），先 DoH 现查 A 记录，不要写死。

## 复现步骤（三发定性）

变量：`VHOST` = 真实租户域名；`IP` = 源站 IP；`U = https://$VHOST/ReportNew/BetZcView`

### 第 1 发 基线
```bash
curl -sk --noproxy "*" --http1.1 --resolve $VHOST:443:$IP \
  -H "Host: $VHOST" -X POST --data-binary "" -D - -o NUL $U
```
```http
HTTP/1.1 302
Location: https://<VHOST>/Member/Index?ReturnUrl=%2FReportNew%2FBetZcView
Content-Length: 0
```

### 第 2 发 全大写 Host
```bash
curl -sk --noproxy "*" --http1.1 --resolve $VHOST:443:$IP \
  -H "Host: $(echo $VHOST | tr 'a-z' 'A-Z')" -X POST --data-binary "" -D - -o NUL $U
```
```http
HTTP/1.1 302
Location: https://<VHOST-全大写>/Member/Index?ReturnUrl=%2FReportNew%2FBetZcView
```
> 大小写逐字保留 ⇒ 不是站点配置里的固定域名，而是请求 Host 原样拼接。

### 第 3 发 任意端口
```bash
curl -sk --noproxy "*" --http1.1 --resolve $VHOST:443:$IP \
  -H "Host: $VHOST:8443" -X POST --data-binary "" -D - -o NUL $U
```
```http
HTTP/1.1 302
Location: https://<VHOST>:8443/Member/Index?ReturnUrl=%2FReportNew%2FBetZcView
```
`Host: ...:80` 同样得到 `https://...:80`（https + 80 错配照拼）⇒ 是 `"https://" + Host + path` 裸拼。

### 第 4 发 证明来源是 Host 不是 SNI
TLS SNI 固定 `VHOST` 不变，只把 Host 换成同 IP 上另一租户：
```bash
curl -sk --noproxy "*" --http1.1 --resolve $VHOST:443:$IP \
  -H "Host: <SIBLING_VHOST>" -X POST --data-binary "" -D - -o NUL $U
# → Location: https://<SIBLING_VHOST>/Member/Index?...
```

## vhost oracle（这条反射唯一的正面复用价值）

同一 IP 上，`Host` 用**已绑定**值 → `302 / len 0`；用**未绑定**值 → `404 / 1231B`（IIS 默认页）。
⇒ 按「302 还是 404/1231」可以枚举该 IIS 站点已注册的租户主机名，比字典 fuzz 更准，且不触发 WAF、不发畸形包。
枚举时保持 SNI 固定为任一有效 vhost，只改 Host。

## 边界实验（决定定级，务必做完）

| 尝试 | 结果 |
|---|---|
| `Host: evil.example`（任意外部域） | 404 / 1231B / SHA1 `072D98FD864A…`（IIS「404 - 找不到文件或目录」） |
| `Host: x.<主域>` / `Host: <主域>` / `Host: www.<主域>` | 404 / 1231B（同上，未绑定即挡） |
| `Host: <VHOST>.evil.example`（后缀伪装） | 404 / 1231B |
| `Host: 127.0.0.1` / `Host: localhost` / 裸 IP | 404 / 1231B |
| 双 Host 头 | 反射**先到**的那个 vhost（无 smuggling 增益） |
| `userinfo@` / `%00` / 尾随空格 | 400 或 404，零命中 |
| absolute-form 请求行（`POST https://x/... HTTP/1.1`） | 404 / 1231B |
| 无 Host / Host 含 `%0d%0a` | 400 / 334B |
| 80 口伪造 Host | 直接断连 |

**结论**：IIS 站点绑定是唯一闸门，且这 7 种绕过全部零命中 ⇒ 攻击者无法把自有域名写进 `Location`，开放重定向不成立。

## 兑现面排查（决定能否升级为密码重置投毒）

发信 / 重置 / 注册路由逐条打（GET 12 条 + POST 4 条，Host 带 `:8443` 变体）：

```
/Member/ForgotPassword  /Member/SendCode  /Free/SendSms  /Free/SendMail
/Member/Register        /System/Mail      ...（共 16 条）
```

结果：**全部 404 / Content-Length 0**，与随机负控路径 `/zz9nx-artex-not-exist9.json` 同形。
同构建 `/Free/VCode` 返回 `200 / 1543B / image/jpeg`，作为「路由存在」的阳性对照，
说明不是信道问题，而是这个构建里**真的没有**发信/重置/注册流程 ⇒ Host 投毒无处兑现。

`ReturnUrl` 侧：
```bash
POST /Member/AjaxLogin HTTP/1.1
X-Requested-With: XMLHttpRequest
Content-Type: application/x-www-form-urlencoded

account=<不存在账号>&password=<错误口令>&code=<有效图码>&mfacode=&ReturnUrl=https://evil.example/
```
```json
HTTP/1.1 200
{"State":3,"Msg":"登录出错","Url":"/Home/Indexx"}
```
与 `ReturnUrl=//evil.example/` 以及**不带 ReturnUrl** 的三发逐字节相同 ⇒ `ReturnUrl` 零反射，开放跳转不成立
（成功分支需有效凭据，未取到；若要升级必须拿到正确口令后复测）。

## 什么时候反而能升级（换目标时先做这一发）

只用外部域名打一发：
```bash
curl -sk --noproxy "*" --http1.1 --resolve $VHOST:443:$IP \
  -H "Host: evil.example" -X POST --data-binary "" -D - -o NUL $U
```
- 回 **302 且 Location 是 `https://evil.example/...`** ⇒ 该站没配绑定（或绑定为 `*`/无主机头），这是**真开放重定向**，可升 medium；
- 回 **404 / 1231B** ⇒ 与本条同构，判 low、结案。

## 失败 / 误判排查

| 现象 | 原因 | 处置 |
|---|---|---|
| Location 恒为站内域 | 站点配置了固定基址或反代重写了 Host | 本条不成立，换入口 |
| 任意 Host 都 302 | 该 IIS 站点未配绑定 / 绑定 `*` | 真开放重定向，升 medium |
| 直连 `000` | 出口 GEO 拦截 / 本地 TUN 接管 | 换出口；`--noproxy "*"`；裸 TLS+Host |
| 把 404/1231B 当"应用层无此功能" | IIS 默认页与应用 404 混淆 | 先用同前缀已知存在的 Action 做阳性对照（如 `/Free/VCode` → 200） |
| 三发字节数不一致 | 打到了 CDN 或不同后端 | `--resolve` 固定源站 IP，核对 `Server` 头 |

## 修复建议（给防守方）

- 不要用请求 `Host` 拼 `Location`/绝对 URL，用配置里的站点基址。
- IIS 侧保持站点绑定白名单（本条正是靠它兜住），并显式拒绝未绑定 Host 而不是回落到默认站。
- 302 的 `ReturnUrl` 做同源校验（成功分支也要校验）。