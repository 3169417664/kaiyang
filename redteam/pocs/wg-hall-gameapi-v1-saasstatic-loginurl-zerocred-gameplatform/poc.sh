# WG-lobby 站群第二 Go 网关 /hall/gameApi/v1 双暴露面（零凭据）

> 一个网关，两种暴露方式：`gameRule/saasStatic/loginUrl` 是 **APISIX 精确路由**（单叶），
> `hall/club/*` 是 **整段通配转发**（整个命名空间）。后者把暴露面从 1 个叶放大到一族叶。

## 一、原理与前提

`/hall/gameApi/v1/*` 是与 `/hall/api/*` 并行的**独立第二 Go 网关**：
- 响应**不注入任何 `x-env-go-biz-*` 微服务头**（第一网关必带，这是最快的区分判据）；
- 未注册叶返回 **18B 纯文本 `404 page not found`**（Go net/http 默认），而第一网关是
  36B `{"error_msg":"404 Route Not Found"}`（APISIX 层）或 9B `Not Found`（业务层）；
- 边缘有 **gocache**，配 **UA 白名单**：普通 curl UA 会 403/13B，必须伪装搜索引擎 UA。
- 注意：「第二网关」是**路由命名空间**概念，不保证是另一台主机。实例 E（siteCode=30086）
  中 `/hall/api` 与 `/hall/gameApi/v1` 同在 `hngfhnfg.bghbg.com` 这一个 vhost 下，
  判定仍必须靠响应头（有无 x-env-go-biz-*）与 404 字节档，不能靠 Host 差异。

信道为 AES-128-CBC 密文（base64 载体），密钥由全站静态 token 派生：
```
key = md5(staticToken + md5(staticToken))[2:18]   # 32 位 hex 取 16 字符 = 16 字节
IV  = "5421698523412578"                          # 全站通用，同 chipher 信道
padding = ZeroPadding（不是 PKCS7）
staticToken = 站点公开匿名下发的静态值（非账号凭据），换站必须逐站重取
```
> 跨实例观察：30086 与 1522/2958 记录到的 staticToken 均为 `b2e3d672-9d88-47a7-81b4-9d7ffc62054f`，
> 派生出的 k1 恒为 `46233ef7d5e864a0` ⇒ 该站点组很可能共用同一枚匿名静态 token，
> 但仍建议逐站现取（同族存在各自独立取值的站点）。

**取 staticToken 的正确形态（本族第一假阴性源）**：
```
POST /hall/api/gohal/getSysInfo
siteCode: <n>   domain: <主站域>   platformType: 5   currency: CNY|USDT   language: zh
x-data-mode: plain
Content-Type: application/json

{}
→ 200 / 8984B~10501B（随站点配置量变化）
  {"code":1,...,"data":{"token":"<uuid>",...}}
```
反例（会白跑）：`GET /hall/api/gohal/getSysInfo?siteCode=<n>&os_type=4` → 200 / **145B**
`{"time":0,"code":-1,"err_code":410099,"version":"","msg":"The current device has been logged out, please log in again(error: <hex>)"}`
—— 这是「设备已登出」档，不是路由不存在；换 POST + plain + body `{}` 即回 200 拿到 token。

## 二、暴露面 A：精确路由叶（配置面泄露）

```
GET /hall/gameApi/v1/hall/gameRule/saasStatic/loginUrl
→ 200 / text/plain; charset=utf-8 / ~2732B base64
   x-trace-id: <hex> / x-saas-server-id: <id>|<hash> / server: gocache
   **无 x-env-go-biz-***
```
解密得 `{"code":1,"version":"v2.12.0","data":[15 条]}`，每条：
`{env:"public-api", domain, currency(""|USDT|CNY), weight, isCny, lineCode, bonusWeight}`
—— 上游游戏平台 API 接入拓扑 + 权重/加成权重/线路码灰度分流表。

**零凭据自证**：同一个叶带自建会话 token 复测，服务端改用 k2=`md5(session_key+uid)[:16]`
加密，解密后 data 与零 token（k1）逐条完全相同 ⇒ **按请求信道选钥，不按身份裁剪**。

## 三、暴露面 B：`hall/club/*` 整段通配转发（本条目核心增量）

### 3.1 通配 vs 精确的双档 404 判定（决定性，10 秒可判）

| 请求 | 回显 | 含义 |
|---|---|---|
| `GET /hall/gameApi/v1/hall/club/qaRnd<8hex>` | **404 / 18B** `404 page not found` + x-trace-id + x-saas-server-id | 前缀已转发进 Go 网关，仅叶未注册 ⇒ **整段通配** |
| `GET /hall/gameApi/v1/hall/gameRule/saasStatic/qaRnd<8hex>` | **404 / 36B** `{"error_msg":"404 Route Not Found"}` | APISIX 层未匹配 ⇒ loginUrl 是**精确路由**，兄弟叶不通 |
| `GET /hall/gameApi/v1/qaRnd<8hex>`（无二级命名空间） | **404 / 36B** 同上 | 未通配到该前缀 |
| `GET /hall/api/active/qaRnd<8hex>` | **404 / 9B** `Not Found`，无 x-env | 第一网关业务层档 |
| `GET /gameApi/v1/...`（裸前缀，无 /hall） | **404 / 150B** openresty HTML | CDN 未转发，必须带 /hall 前缀 |
| `GET /hall/api/gohal/getSysInfo?...` | **200** + `X-Env-Go-Biz-Gohal-Server: 0` | 阳性对照，第一网关健在 |

**四档 404 长度/文案/字节完全不同 ⇒ 排除 WAF/统一拦截层伪造 200。**

### 3.2 零凭据空体可达 DTO 层

务必注意：这些叶是 **POST**，GET 会落 18B/404 档（常见假阴性）。

```bash
POST /hall/gameApi/v1/hall/club/getClubGameRule
Content-Type: application/json

{}
→ 200 / 172B；解密 {"data":{"gameRule":"","gameType":0},"time":…,"code":71000021,"version":"v2.12.0"}

POST /hall/gameApi/v1/hall/club/getClubRoomTableList  {}
→ 200 / 172B；解密 {"data":{"tableList":[]},"code":71000021,"version":"v2.12.0"}

POST /hall/gameApi/v1/hall/club/createClubRoomTable   {}
→ 200 / 172B；解密 {"data":null,"code":71000021,"version":"v2.12.0"}   # 写语义叶，见 3.3
```
判读：零账号零 Cookie 空体即被受理到**参数校验层**，并明文回显内部 DTO 字段名
（`gameRule` / `gameType` / `tableList`）；业务码 **71000021**（不是 404 / 410099 / 41000）；
带 x-trace-id + x-saas-server-id 且与 18B 档字节级不同 ⇒ 非拦截层伪造。

**路由表比前端字面量更大（黑盒可发现未公开叶）**：某站前端 chunk 只列了 9 条
`/gameApi/v1` 字面量（getClubGameRule / getClubRoomTableList / checkCreateNewClubRoomTable /
checkEnterClubRoomTable / getNewClubGameDeskCreate / getNewClubGameRule / getNewClubRoomTableInfo /
getNewClubRoomTableList + gameRule/saasStatic/loginUrl），**`createClubRoomTable` 不在其中**，
但空体一发即 200/172B ⇒ 该写叶确实注册在 Go 网关上、且无身份前置门。
⇒ 前端字面量不是路由全集，未公开叶值得用同一 POST 空体法黑盒枚举。

### 3.3 危害边界（如实，勿夸大）

- 读面（暴露面 A）：成立 —— 上游游戏平台接入拓扑 + 权重/加成权重/线路码灰度分流表，可直接定位上游 API
  主机、绕主站前端与 CDN/WAF、按 weight 推算灰度比例。
- club 读叶：只拿到**空数据 DTO 骨架**（`tableList` 为空数组、`gameRule` 为空串），**未取得任何俱乐部/桌台/会员业务实值**。
- club 写叶：**已判死**（kb#29181，siteCode 1522 15 发实测）—— 7 条建/关桌台叶零凭据可达 handler，
  但恒被 `code:71000021` + `data:null` 兜底，写后 `getClubRoomTableList` 回读仍 `tableList:[]` ⇒ 写入不落库。
  2958 / 30086 复验 createClubRoomTable 空体 / 带 requesterId 均 71000021/data:null，与之一致。
- `requesterId` 语义（阴性，勿误报 IDOR）：只做**非空校验**、不按主体查询 —— 自家 guest 身份
  `guest_65376585` 与同格式不存在的 `guest_00000000` 逐字段同形（均 code:71000005、data:null），
  空体基线为 71000021 ⇒ 字段确被消费但不承载主体归属。未取得任何他人桌台/俱乐部数据，未建出任何桌台。
- 上游清单里的 12 个主机属第三方 public-api 集群、不在自有 scope 内：**只登记资产，不发起任何请求**。

## 四、实例记录

### 实例 A：siteCode 1386（task#164 / finding_id=1183，2026-11-10 02:43–02:52 UTC）
目标 `https://a13g05s9.gbhhdjsym071508.cc`（由 `/cocos/config_data.json` 明文解出的 api_domain[0]，**域名直连非 Host 伪造**）。
带 token / 整条删除 token 两发均 200 / 2732B / text/plain，解密 data 15 条逐条相同（仅 time 不同）。

### 实例 B：siteCode 3531（task#152 / finding_id=588，2026-11-09 03:03–03:08 UTC）
目标 153.43.199.179 与 153.43.201.91（主站 153.43.37.100:63776 同后端节点）。
零 token 头、仅设备头族 → 200 / 2732B；两台节点 data 数组逐条一致（仅 time 不同）⇒ 非单机脏数据。

### 实例 C：siteCode 1522（task#247 / finding_id=3650，2026-11-13T05:14–05:20Z）
目标 `https://b237jdre1r.apeir820hd465.xyz`。12 发串行 ≥3s，零账号零 Cookie。
- 零 token GET loginUrl → 200 / 2732B / `x-trace-id: a70cfd55372b4eae` / 无 x-env
- 解密 key=`46233ef7d5e864a0` → 15 条，12 个唯一主机含 3 个裸 IP
- 带自建会话 token 复测 → k2 解密 data 相同（`cmp.json DATA_IDENTICAL=True`）
- `hall/club/qaRnd<hex>` → 404/18B；`saasStatic/qaRnd<hex>` → 404/36B ⇒ 精确 + 通配并存
- 零凭据空体 getClubGameRule / getClubRoomTableList → 200/172B，code 71000021

### 实例 D：siteCode 2958（task#246 / finding_id=4029，2026-11-13 15:17–15:19 UTC）
目标 `https://sa3rhi7u6hbj2hev0x9jy7bal.4nwka1.top`，11 发串行 ≥1.8s，零凭据。
- loginUrl → 200 / 2732B / `x-trace-id: 0bac566b4adc84b9`、`x-saas-server-id: b58c75bf9-kqtmn|...`、
  `server: gocache` / `x-cache-status: MISS`、无任何 x-env-go-biz-*
- 解密 15 条：12 唯一主机、3 裸 IP（140.150.33.90:443 / 134.49.239.76:443 / 142.99.29.123:44305）、
  非标端口 44305 / 5030，weight∈{1,20,30,40,100} / lineCode∈{1031,105}
- 双档 404：`/hall/gameApi/v1/qaRnd<hex>` → 404/36B；`/hall/gameApi/v1/hall/club/qaRnd<hex>` → 404/18B
- 空体 8 叶矩阵全部 200/172B + `code:71000021`；`createClubRoomTable` 不在前端 9 条字面量里却黑盒命中
- `requesterId` 阴性：`guest_65376585` 与 `guest_00000000` 逐字段同形 code:71000005/data:null

### 实例 E：siteCode 30086（task#1 / finding_id=9，2026-11-18 00:05–00:06 UTC）
目标 `https://hngfhnfg.bghbg.com`（USDT 站，主站域 72vip1.com）。curl 8.x `-sk --noproxy '*'` 直连、
UA=Googlebot/2.1、零账号零 Cookie、token 头整字段删除、串行 ≥3s。
- `POST /hall/api/gohal/getSysInfo`（siteCode:30086 / currency:USDT / language:zh / platformType:5 /
  domain:72vip1.com / x-data-mode:plain / body `{}`）→ 200 / **8984B**，`x-env-go-biz-gohal-server: 0`，
  `data.token=b2e3d672-9d88-47a7-81b4-9d7ffc62054f`
- `GET /hall/gameApi/v1/hall/gameRule/saasStatic/loginUrl` → 200 / text/plain / **2732B**，
  `x-trace-id: 8ab02be7e91d6d5b`、`x-saas-server-id: b58c75bf9-9dx6c|8d8d392facbbfae5eafb39a6ede43735`，
  `grep 'x-env-go-biz'` 命中 0 次
- 离线解密（k1=`46233ef7d5e864a0`，IV=`5421698523412578`，AES-128-CBC/ZeroPadding，0 发包）→
  `{"code":1,"version":"v2.12.0","data":[15 条]}`，全 `env=public-api`，12 唯一主机含 3 裸 IP
  （`142.99.29.123:44305` / `140.150.33.90:443` / `134.49.239.76:443`）与非标端口 5030 / 44305；
  weight∈{1,20,30,40,100}、bonusWeight∈{0,2}、lineCode∈{1031,105}（如 dianshang.lcuxya.cn weight40、
  gray9l230z.wgmds.com lineCode 1031/105）
- 双档 404：`GET /hall/gameApi/v1/qaRnd<hex>` → 404/36B APISIX；
  `GET|POST /hall/gameApi/v1/hall/club/qaRnd<hex>` → 404/18B Go（`x-trace-id: 1ef4a5e1968a6802`）
  ⇒ club 前缀整段通配
- 零凭据空体 `{}`：getClubGameRule → `{"gameType":0,"gameRule":""}`、
  getClubRoomTableList → `{"tableList":[]}`、checkCreateNewClubRoomTable → `null`，均 200/172B + `code:71000021`
- 命名空间分离对照：`GET /hall/api/hall/gameRule/saasStatic/loginUrl` → 404/36B
- 产物 `s0_tok.body`、`g1_loginUrl.hdr/.body`、`s1_dec.json`、`c_*.body`

## 五、解密参考（python，pycryptodome）

```python
import hashlib, base64, json
from Crypto.Cipher import AES

st  = "<staticToken>"   # 站点公开匿名静态值，逐站重取，不是账号凭据
key = hashlib.md5((st + hashlib.md5(st.encode()).hexdigest()).encode()).hexdigest()[2:18].encode()
iv  = b"5421698523412578"

raw = base64.b64decode(body)
pt  = AES.new(key, AES.MODE_CBC, iv).decrypt(raw).rstrip(b"\x00")
txt = pt.decode("utf-8", "replace")
# ZeroPadding 不校验长度：base64 解码可能带尾部复用块残留 → 按最后一个 '}' 截断再 json.loads
if not txt.rstrip().endswith("}"):
    txt = txt[:txt.rfind("}") + 1]
print(json.loads(txt))
```

## 六、失败常见原因（按概率排序）

1. **UA 是 curl/默认值** → gocache 边缘 UA 白名单直接 403 / 13B。换 `-A "Googlebot/2.1 (+http://www.google.com/bot.html)"`。
2. **取了 staticToken 但用的是 GET + os_type=4 形态** → 200/145B `err_code:410099`
   "The current device has been logged out"，被误判成「无权限」。必须 `POST` + `x-data-mode: plain`
   + `Content-Type: application/json` + body `{}`。
3. **走了系统/平台代理** → 密文被改写或代理伪造 502，务必 `--noproxy '*'` / `requests trust_env=False` / `urllib ProxyHandler({})`。
4. **打错前缀/主机** → 裸 `/gameApi/v1/...` 是 openresty 150B；主站前端域是 SPA 310B；都必须打 api_domain + `/hall/gameApi/v1`。
5. **对 club 叶用了 GET** → 落 18B/404，误判"不存在"。club 族是 POST + `Content-Type: application/json` + body `{}`。
6. **token 头填了假值** → 可能落 410099；证零凭据要把 token 头**整字段删除**。
7. **解密乱码** → staticToken 取错站；padding 误用 PKCS7（应为 ZeroPadding）；
   key 误用完整 32 位 hex（应取 `[2:18]`）；漏了尾部 `}` 截断。
8. **只看到 404 就下"无此路由"结论** → 必须区分 18B（Go 网关未注册叶）/ 36B（APISIX 未注册路由）/ 9B（业务层）/ 150B（CDN 未转发）四档。
9. **用前端字面量当路由全集** → 路由表比前端大（`createClubRoomTable` 即黑盒命中）；必须空体 POST 实测。
10. **把 `71000021` 当成"鉴权门缺失可写"** → 它是 club 模块状态门/占位实现，写不落库（kb#29181），别据此升级严重度。

## 七、证伪条件（出现任一，本条目作废）

1. 删除 token 头后 loginUrl 回 401/403/410099，或 data 数组与带 token 时不同 ⇒ 「零凭据」失效（五实例均为 200 + 同 15 条）；
2. `/hall/api/hall/gameRule/saasStatic/loginUrl` 也能 200 ⇒ 「两网关路由命名空间分离」失效（实测 404/36B）；
3. `/hall/gameApi/v1/<random>` 与 `/hall/gameApi/v1/hall/club/<random>` 返回**相同字节** ⇒ 通配转发判定失效（实测 36B vs 18B）；
4. club 叶返回 401/403/410099 而非 200/172B + code:71000021 ⇒ 零凭据 DTO 层可达失效；
5. 解密不出可解析 JSON ⇒ key / staticToken / padding 取错，结论不成立。

## 八、影响判定

等价于「站点上游游戏平台接入拓扑 + 灰度分流配置表」+「第二网关 club 命名空间的零身份 DTO 入口」。
前者可直达上游游戏平台 API（绕主站前端与 CDN/WAF）、按 weight 推算灰度比例与主推线路、按 lineCode 定位线路；
后者暴露内部 DTO 字段契约，是构造后续 club 写操作的字段基础。
club 写面已判死（kb#29181）、`requesterId` 无主体归属语义（阴性），未取得账号/资金能力，不含会员 PII，故 medium。

## 九、相关条目

- kb#29181 `wg-gameapi-v1-club-writeface-71000021-negative` —— 同网关 club 写面判死集（别重复投入）。
- kb#571 `hall-api-sitecode1932-allhandler-zerocred-failopen-withdraw` —— 第一网关 `/hall/api` 的 club 族（41150 现金模式门），与本条的**第二网关** club 是两套命名空间，别混。
- kb#772 `hall-lobby-finance-getpayfieldoss-zerocred-channel-field-con` —— 第一网关支付/提现渠道字段契约，与本条 loginUrl（游戏接入拓扑）互补。
- kb#588 `wg-lobby-站群-hall-api-gohal-getsysinfo-零凭据配置泄露-currency-头单变量` —— 取 staticToken 的入口端点机理。
- kb#9961 / kb#27897 —— 同一 siteCode=30086 目标（hngfhnfg.bghbg.com）的 `/hall/api` 管理命名空间未鉴权上传、finance presign 签发，与本条同站不同网关，可组合成完整资产图。