# /hall/api/lobby 四条配置叶零凭据明文下发：全站前端配置树 + 第三方客服 SaaS 租户 key + 运营元数据

## 一、结论一句话

`/hall/api/lobby/` 前缀下四条配置叶在**token 请求头整字段删除**的零凭据条件下全部 200 且**明文**返回（不经 k1 加密），回吐全站前端配置树：客服入口统一携带第三方客服 SaaS 租户 key、运营联系邮箱、APP 下载/定制包外链、品牌域名阶梯与 `siteInfo` 运营元数据。同批随机叶 404 + 172B 密文信封，证明是逐 action 注册的真实 handler，不是统一拦截层伪造 200。

## 二、前置条件

1. 零账号 / 零 Cookie / 零签名：`token` 请求头**整字段删除**（不填空串、不填假值——填假值反而可能落 410099）。
2. 直连目标网关：`curl --noproxy '*'` 或 `urllib ProxyHandler({})` / `requests trust_env=False`；走环境代理会改写或伪造 502。
3. UA 必须是 `Googlebot/2.1 (+http://www.google.com/bot.html)`：普通 curl UA 被 gocache 边缘 UA 白名单拦成 403/13B。
4. 打的是 `/hall/api` 真网关（叶响应带 `X-Env-backcenter-biz-*: 0` 与 `X-Env-backcenter-gateway-external: 0`）；打主站前端域只会回 SPA 404 / 310B。
5. 已知目标 siteCode 与主站 domain（公开面可取得）。

## 三、复现（同批、同头族、逐发串行 ≥3.3s）

公共头族：

```
siteCode: <siteCode>
domain: <主站域名>
platformType: 5
currency: CNY
language: zh-CN
x-data-mode: chipher
x-version: <前端版本号>
User-Agent: Googlebot/2.1 (+http://www.google.com/bot.html)
（无 token 头、无 Cookie、无签名）
```

### 叶 1 · 站点配置（明文，1.3 万字节量级）

```http
GET /hall/api/lobby/webapi/optimizationV2/site/config HTTP/1.1
```

实测：`200`，`Content-Type: application/json`，body 直接 `json.loads` 成功（**未走 k1 解密**），顶层键形如：

```
{"version":"v2.x.x","code":1,"msg":"success","data":{
  "brandLogoUse":{...,"findUs":{"backEmail":"<运营邮箱>","backDomain":"<回跳域>","domainText":"<官网品牌域名阶梯>"}},
  "layoutDesign":{...},
  "engageLabWebPush":{"webMasterSecret":"","webKey":""},   ← 本实例两项均为空串
  "sysLoadingBackdrop":{...},
  "channelGlobalConfig":{...}}}
```

### 叶 2 · 注入数据配置（明文，2.4 万字节量级，泄露主战场）

```http
GET /hall/api/lobby/injectedDataConfig HTTP/1.1
```

`data` 顶层键：`publicityInfo` / `optimizationConfig` / `siteInfo` / `appDownloadInfo`。

- `appDownloadInfo.onlineService[0..2].customerUrl` 三条，统一携带**第三方客服 SaaS 租户 key**：

```
https://<在线客服域名>/index?key=<REDACTED>
https://<备用客服IP1>:<高端口>/index?key=<REDACTED>
https://<备用客服IP2>:<高端口>/index?key=<REDACTED>
```

> 该 key 为第三方客服 SaaS 侧的租户鉴权值（32 位 hex），不属本站会话/数据库/云凭据。**入库正文一律脱敏**，实际复现时从响应里自取，勿抄历史值。

- `siteInfo`：`siteName` / `title` / `siteCode` / `parentSiteCode` / `deployEnv` / `skinId` / `agentName` / `timeZone`，以及 `holidayThemes[0].custom.operator`（后台操作员标识，可与同族 gohal/staffAllV3 的 `updateBy` 交叉比对同一运营者）。

### 叶 3 / 叶 4 · 游戏配置与币种（仅运营元数据，用于圈定泄露边界）

```http
GET /hall/api/lobby/platformGameConfig
GET /hall/api/lobby/currencyInfo/getAllCurrency
```

- `platformGameConfig` → 200（1.7 万字节量级），x-env 含 `backcenter-biz-game-manager: 0`；`data` 键 `platformCateExtLink` / `liveGame` / `specialGame` / `hotList`，**仅游戏元数据，无主机无凭据**。
- `currencyInfo/getAllCurrency` → 200（4 万字节量级），币种列表与汇率（`siteRate` / `usdtRate`）。

### 阴性对照（关键，排除统一拦截层伪造 200）

```http
GET /hall/api/lobby/qaRnd<随机后缀>
```

实测 `404 / 172B`，body 为 **k1 可解**的未注册信封 `{"version":"v2.x.x","time":...}`。

⇒ **200 档为明文、404 档为密文信封**，两档字节级分离 ⇒ 逐 action 注册，上面四条 200 是差异化 handler。另可用同族已知真实业务叶做阳性对照（如 `site/getSiteInfo?siteCode=<sc>&os_type=4`）。

## 四、判据速查

| 观察 | 结论 |
|---|---|
| 删 token 头后四条叶全 200 + 五枚 `x-env` 头 | 零凭据可读成立 |
| body 直接 `json.loads` 成功（非 base64 密文） | 明文下发成立（未走 k1/chipher） |
| 随机叶 404 + 172B 且为 k1 密文信封 | 逐 action 注册，200 非伪造 |
| `customerUrl` 里带 `?key=<32hex>` | 第三方 SaaS 租户 key 泄露 |
| `engageLabWebPush.webMasterSecret` 为空串 | 该实例**不**泄露推送主密钥（勿照搬他站结论） |
| 全文扫描 AKIA/LTAI/AIza/sk-/ghp_/xox/botToken、`secret`/`privateKey`/`accessKey`/`password` 值、RFC1918 | 必须逐项统计；本实例除客服 key 外为 0 |

## 五、常见失败原因

| 现象 | 原因 / 处理 |
|---|---|
| 403 / 13B | 用普通 curl UA，被 gocache 边缘 UA 白名单拦；换 `Googlebot/2.1 (+http://www.google.com/bot.html)` |
| 404 / 310B 整页 HTML | 打到了主站前端域，不是 `/hall/api` 真网关 |
| HTTP 200 但 `err_code=410099` | token 头填了假值；必须**整字段删除** |
| HTTP 200 但 `err_code=41000 Failed to obtain server` | 缺 `siteCode` / `domain` 头 |
| 200 但 body 是 base64 密文 | 该叶走 chipher；`x-data-mode: chipher` + k1 解密，或换叶 |
| 走了环境代理 → 超时/000/502 | `--noproxy '*'` / `trust_env=False` / `ProxyHandler({})` 强制直连 |

## 六、敏感项全量扫描口径（把定级钉死的关键一步）

对四条叶**解密后全文**（含 2.4 万字节 injected 全树）做正则普查，逐项给出计数而不是"没看到"：

```
AKIA / AKID / LTAI / AIza / botToken → 0
64 位 hex → 0
32 位 hex → 仅第三方客服 SaaS 租户 key（与既有 finding 同一字面量，非新密钥）
secret|privateKey|signKey|appSecret|accessKey|password|webMasterSecret 的【值】 → 0
OSS securityToken / JWT / bearer / sk- / ghp_ / xox → 0
RFC1918 私网 IP → 0
邮箱 → 仅一处运营方公开联系邮箱（非账号凭据）
```

结论口径：得到的是「全站前端配置树 + 运营元数据 + 客服入口 + 下载外链」，**未取得会员/员工 PII、未取得云 AK/SK、未取得可登录本站的会话或口令** ⇒ 定 low；若能在客服 SaaS 侧用该 key 读历史会话/接管租户，应升 high 并另立 finding。

## 七、与既有条目的边界（不重复）

- `hall-lobby-webapi-siteconfig-engage-lab-webpush-master-secre`（siteCode 1565）：同族同两条叶，但泄露物是**推送主密钥**；本实例 `engageLabWebPush.webMasterSecret` / `webKey` **均为空串**，**证否**该假设可平移到本站——这是本条的独立增量。
- 另有数条同族条目分别覆盖 `site/getSiteInfo` 设备闸、`finance/getPayFieldOss`、`gohal/staffAllV3`、`certify/uploadpay` 等，均为**不同端点 / 不同微服务**；本条只做 lobby 四叶的**逐字段审计**与敏感项封死。

## 八、证伪条件

1. 删 token 头后四条叶任一返回 401/403/410099 或 172B 未注册信封 ⇒ 零凭据可读不成立。
2. 随机叶也回 200 同形态 ⇒ 逐 action 注册结论失效（可能是统一拦截层）。
3. 响应体为 base64 密文而非明文 JSON ⇒ 「明文下发」不成立。
4. 全字段扫描能扫出 AK/SK、RFC1918 或会员/员工 PII ⇒ 应升级定级。

## 九、影响与修复

- 缺陷本体：公开前端配置树与凭证类字段未分级，第三方 SaaS 租户 key 随任意访客可读的配置整体下发。
- 实际危害：① 可冒充站点接入其客服 SaaS 租户（若该 key 可读会话即升级）；② 运营邮箱 + 客服备用 IP/端口 + 下载外链构成完整社工/钓鱼画像；③ 配置树可离线还原前端行为，辅助后续测试。
- 修复：配置接口按字段分级，凭证类字段（客服 key、推送密钥）不下发前端，改由服务端代理持有；token 头缺失应按动作拒绝，而不是回落到匿名可读。

## 十、检索词

/hall/api/lobby、optimizationV2/site/config、injectedDataConfig、platformGameConfig、getAllCurrency、零凭据配置泄露、明文下发、客服 SaaS key、customerUrl、运营邮箱、siteInfo、x-env-backcenter、gocache UA 白名单、Googlebot UA