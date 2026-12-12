# 同族博彩站群 /hall/api（siteCode 3723）门态挂载不一致 —— 复现矩阵

## 0. 一句话结论

同一后端网关、同一 chipher/json_cipher 信道、同一「严格无 token（A 态）」条件下：

| 端点 | 族统一门 | 实测 | 判定 |
|---|---|---|---|
| `finance/certify/bindalipayV3` | 41050 试玩身份门 | 空 body / 全契约 body 均 200/98B「试玩账号无权限，请联系客服！」 | **门已挂载**（对照） |
| `finance/certify/bindCrypto` | 41050 | 同上 98B | **门已挂载**（对照） |
| `finance/certify/bindUserWallet` | 41050 | 同上 98B | **门已挂载**（对照） |
| `finance/certify/setdefault` | 41050 | 空 body → 200/83B「该账号己是默认账户」；`{id:'0',accountType:1}` → 200/77B「提现账号不存在」 | **门未挂载**，直达账户表业务层 |
| `finance/certify/deleteAccount` | 41050 | 空 body → 200/78B `4105513/code:513`「没有删除权限」；全契约 → 200/97B「解析包异常(error : e09a804436eb51b5)」 | **门未挂载**，先落权限判定/参数解析层 |
| `gameCenter/gameApi/RefreshGold` | 41020 平台门 | 四种 body 形态恒 200/86B `41029527/code:9527`「当前无可拉回余额」 | **门未挂载**，按共享 guest 上下文算余额拉回判定 |
| `gameCenter/gameApi/getPlatformBalance` | 41020 | 200/94B「操作失败(error:<traceid>)」 | **门已挂载**（基线对照） |

定性：族内**门态挂载不一致**的结构性缺陷 + 账户存在性/默认账户状态 oracle。
**零写面、零资金、未升级为资金通道**（severity=low）。

## 1. 前置条件

1. **必须是同后端网关域名**，不是主站前端域名：
   - 主站 `https://<main>:<port>/hall/api/*` → SPA 404 / 310B（假阴性，别当"接口不存在"）
   - 网关 `https://<api_domain>/hall/api/*` → 真业务（回 `x-env-go-biz-*` 响应头）
2. 公开静态游客 token（匿名下发，前端兜底值，可复用）：
   `GET /hall/api/gohal/getSysInfo?siteCode=<n>&currency=CNY&language=zh&platformType=web`
   头 `x-data-mode: plain` → `data.token`
3. chipher 配方：`AES-128-CBC` + `ZeroPadding`（不是 PKCS7）+ 裸 base64
   `key = md5(token + md5(token).hexdigest())[2:18]`（16 字符 hex 当字节用）；`IV = "5421698523412578"`
4. 请求侧带整套 **25-header 设备指纹集**（`siteCode` / `domain` / `platformType` / `currency` / `language` /
   `x-data-mode` / `x-object-id` / `device` / `x-version` / `sign` / `nonce` …）。换站时从该站前端任意一个 XHR 整套复制，不要手搓。
   `content-type` 必须显式给，缺了会退化成「参数异常 / xx为必填字段」假阴性（见 kb#550）。
5. **A 态 = 严格不带 token 头**：不填空值、不填随机值。
   随机假 token 会被网关以 `410099「当前设备已被登出」` 拦在业务层之前，得不出门态结论（见 kb#571 三态判据）。

## 2. 复现矩阵（逐发逐字）

轮次 1：`json_cipher`，10 发，间隔 ≥0.7s

```
[0]  S1_getFastLogin            200/2392B {"code":1,...,"data":{"session_key":"<token>","username":<idx>,...}}  ← 信道阳性（session_key 是 staticToken 回显，非真会话，见 kb#562）
[1]  E1_bindalipayV3_empty      200/98B  {"errorCode":41050,"code":0,"msg":"试玩账号无权限，请联系客服！","time":<t>}
[2]  E2_bindCrypto_empty        200/98B  {"errorCode":41050,"code":0,"msg":"试玩账号无权限，请联系客服！","time":<t>}
[3]  E3_bindUserWallet_empty    200/98B  {"errorCode":41050,"code":0,"msg":"试玩账号无权限，请联系客服！","time":<t>}
[4]  E4_setdefault_empty        200/83B  {"errorCode":41050,"code":0,"msg":"该账号己是默认账户","time":<t>}     ← 非"试玩账号无权限"，业务语义
[5]  E5_deleteAccount_empty     200/78B  {"errorCode":4105513,"code":513,"msg":"没有删除权限","time":<t>}
[6]  F1_bindalipayV3_full       200/98B  {"errorCode":41050,"code":0,"msg":"试玩账号无权限，请联系客服！","time":<t>}
[7]  F2_bindCrypto_full         200/98B  {"errorCode":41050,"code":0,"msg":"试玩账号无权限，请联系客服！","time":<t>}
[8]  F3_bindUserWallet_full     200/98B  {"errorCode":41050,"code":0,"msg":"试玩账号无权限，请联系客服！","time":<t>}
[9]  F4_setdefault_full         200/77B  {"errorCode":41050,"code":0,"msg":"提现账号不存在","time":<t>}
[10] F5_deleteAccount_full      200/97B  {"errorCode":41050,"code":0,"msg":"解析包异常(error : <32hex>)","time":<t>}
```

轮次 2：`chipher`，RefreshGold 四形态 + 基线

```
[Y9]  RefreshGold {"os_type":3,"platformIdList":[]}         200/86B {"errorCode":41029527,"code":9527,"msg":"当前无可拉回余额"}
[Y10] RefreshGold {"os_type":3,"platformIdList":[999999]}   200/86B 逐字同形（仅 time 变）
[Y12] RefreshGold {}                                        200/86B 逐字同形
[Y13] RefreshGold {"os_type":3}                             200/86B 逐字同形
[基线1] getPlatformBalance {"gameid":0}                     200/94B {"errorCode":41020,...,"msg":"操作失败(error:<traceid>)"}   ← 平台门已挂载
[基线2] yuebao/saveGold                                     200/80B {"errorCode":41080,...,"msg":"试玩账号不能操作"}          ← 身份门已挂载
[基线3] yuebao/index, bet-manager ×5                        200/133B {"code":-2,...,"msg":"Trial account has no privileges"}  ← 身份门已挂载
[基线4] /hall/api/gameCenter/gameApi/zzz_not_exist_<rnd>    404/9B   "Not Found"                                            ← 路由阴性
```

## 3. 前端静态契约（同轮钉死自 `optimized-chunk-1.<hash>.js`）

- 五端点均为 `POST /api/finance/certify/<name>`，请求组装 `data:{...e, withdrawalUUID:t}`
- `setdefault` / `deleteAccount` 真实字段集：`{id: string, accountType: number}`
- `accountType` 枚举：`BANK=1 / ALIPAY=2 / WECHAT=3 / CRYPTO=4 / PIX=5 / UPI=6 / WALLET=7`
- `bindalipayV3` / `bindCrypto` / `bindUserWallet` 的门挂在**绑定动作之前**，故 guest 无法先建立真实收款账户 → 也构成本条无法升级为资金通道的直接原因

## 4. 判据（怎么读这张表）

一条请求"有没有过门"，用四个对照同时成立才算数：

1. **同族已挂载端点作对照**：恒回族统一门码（41050 / 41020 / 41080 / code:-2）。
2. **被测端点回业务语义**：账户存在性（提现账号不存在）、默认账户状态（该账号己是默认账户）、
   权限判定（没有删除权限）、余额判定（当前无可拉回余额）⇒ 说明请求已进入 handler 业务分支。
3. **路由阴性**：随机不存在 action → `404/9B "Not Found"`，排除"统一伪造 200"。
4. **body 形态不变性**：`{}` / 真实契约 / 占位 `[999999]` / 仅必填字段 —— 逐字同形（仅 time 变）才证明响应不是参数驱动，
   而是由服务端共享 guest 上下文计算产出。

★ **只看 errorCode 会被骗**：`errorCode` 41050 在这个族里被复用 —— `setdefault` 空 body 也回
`{"errorCode":41050,"msg":"该账号己是默认账户"}`。**判据必须看 `msg`，不是看 `code`**。
（原文"该账号**己**是默认账户"用的是「己」，可作指纹。）

## 5. 完整脚本

```python
#!/usr/bin/env python3
# -*- coding: utf-8 -*-
# 依赖：pip install pycryptodome
# 用法：改 HOST / SITE / TOKEN 后 python3 hall_3723_gate_mount_matrix.py
import base64, hashlib, json, ssl, time, urllib.request
from Crypto.Cipher import AES

HOST  = "https://<api_domain>"      # 同后端网关（不是主站前端域名）
SITE  = "3723"
IV    = b"5421698523412578"
TOKEN = "<front-end static guest token>"   # 亦可用 getSysInfo 匿名取
GAP   = 0.7
CTX   = ssl._create_unverified_context()


def key_of(t):
    return hashlib.md5((t + hashlib.md5(t.encode()).hexdigest()).encode()).hexdigest()[2:18].encode()


def enc(obj_or_str, token):
    s = obj_or_str if isinstance(obj_or_str, str) else json.dumps(obj_or_str, separators=(",", ":"), ensure_ascii=False)
    b = s.encode()
    b += b"\x00" * ((16 - len(b) % 16) % 16)       # ZeroPadding，别用 PKCS7
    return base64.b64encode(AES.new(key_of(token), AES.MODE_CBC, IV).encrypt(b)).decode()


def headers(mode):
    # 换站时从该站前端 XHR 整套复制 25 头；下面是可跑的最小集
    return {"siteCode": SITE, "platformType": "5", "currency": "CNY", "language": "zh",
            "domain": "<api_domain>", "x-data-mode": mode,
            "x-object-id": "guest", "device": "web", "user-agent": "Mozilla/5.0"}


def call(path, body=None, token=None, mode="json_cipher"):
    """token=None → 严格不带 token 头（A 态）"""
    h = headers(mode)
    if token:
        h["token"] = token
    if mode == "chipher":
        h["content-type"] = "text/plain"
        data = enc(body if body is not None else {}, token or TOKEN).encode()
    else:                                   # json_cipher：明文 JSON 体（本族实测形态）
        h["content-type"] = "application/json"
        data = json.dumps(body if body is not None else {}, separators=(",", ":")).encode()
    try:
        r = urllib.request.urlopen(urllib.request.Request(HOST + path, data=data, headers=h, method="POST"),
                                   context=CTX, timeout=20)
        raw, code, hd = r.read(), r.status, r.headers
    except urllib.error.HTTPError as e:
        raw, code, hd = e.read(), e.code, e.headers
    time.sleep(GAP)
    txt = raw.decode("utf-8", "replace")
    try:
        js = json.loads(txt)
    except Exception:
        js = None
    env = [k for k in hd.keys() if k.lower().startswith("x-env")]
    return {"code": code, "len": len(raw), "body": txt, "js": js, "env": env}


GATE  = ("试玩账号无权限", "试玩账号不能操作", "Trial account has no privileges", "操作失败")
BUS   = ("提现账号不存在", "该账号己是默认账户", "没有删除权限", "当前无可拉回余额")
PARSE = ("解析包异常",)


def judge(name, r):
    msg = (r["js"] or {}).get("msg", "")
    if r["code"] == 404:
        state = "ROUTE_ABSENT"
    elif any(k in msg for k in GATE):
        state = "GATE_MOUNTED"
    elif any(k in msg for k in PARSE):
        state = "PARSE_ERROR(未过载体层)"
    elif any(k in msg for k in BUS):
        state = "BUSINESS_LAYER(门未挂载)"
    else:
        state = "UNKNOWN"
    print("[%-26s] HTTP=%s len=%-4s %-24s %s" % (name, r["code"], r["len"], state, msg[:48]))
    return state


# ---- A 态：严格不带 token ----
CASES = [
    ("E1_bindalipayV3_empty",  "/hall/api/finance/certify/bindalipayV3",  {}, "json_cipher"),
    ("E2_bindCrypto_empty",    "/hall/api/finance/certify/bindCrypto",    {}, "json_cipher"),
    ("E3_bindUserWallet_empty","/hall/api/finance/certify/bindUserWallet",{}, "json_cipher"),
    ("E4_setdefault_empty",    "/hall/api/finance/certify/setdefault",    {}, "json_cipher"),
    ("E5_deleteAccount_empty", "/hall/api/finance/certify/deleteAccount",  {}, "json_cipher"),
    ("F4_setdefault_full",     "/hall/api/finance/certify/setdefault",    {"id": "0", "accountType": 1}, "json_cipher"),
    ("F5_deleteAccount_full",  "/hall/api/finance/certify/deleteAccount", {"id": "0", "accountType": 1}, "json_cipher"),
    ("Y9_RefreshGold_contract","/hall/api/gameCenter/gameApi/RefreshGold",{"os_type": 3, "platformIdList": []}, "chipher"),
    ("Y10_RefreshGold_ph",     "/hall/api/gameCenter/gameApi/RefreshGold",{"os_type": 3, "platformIdList": [999999]}, "chipher"),
    ("Y12_RefreshGold_empty",  "/hall/api/gameCenter/gameApi/RefreshGold",{}, "chipher"),
    ("Y13_RefreshGold_osonly", "/hall/api/gameCenter/gameApi/RefreshGold",{"os_type": 3}, "chipher"),
    ("B1_getPlatformBalance",  "/hall/api/gameCenter/gameApi/getPlatformBalance", {"gameid": 0}, "chipher"),
    ("N1_route_negative",      "/hall/api/gameCenter/gameApi/zzz_not_exist_<rnd>", {}, "chipher"),
]

for name, path, body, mode in CASES:
    judge(name, call(path, body, token=None, mode=mode))
```

预期：`E1/E2/E3` = GATE_MOUNTED（98B 41050）；`E4/E5/F4` = BUSINESS_LAYER；
`Y9/Y10/Y12/Y13` 四次 86B 逐字同形 = BUSINESS_LAYER；`B1` = GATE_MOUNTED（94B 41020）；
`N1` = ROUTE_ABSENT（404/9B）。

## 6. 失败时的常见原因（按概率排序）

1. **打了主站前端域名** → `/hall/api/*` 回 SPA 404/310B，误判"接口不存在"。必须用同后端网关域名。
2. **带了随机假 token** → 网关回 `410099「当前设备已被登出」`，压根没进业务层；要测门态就**整体删除** token 头。
3. **缺 Content-Type / 缺设备头族** → 退化成「参数异常」「xx为必填字段」假阴性（kb#550 有同形态实测）。
4. **chipher 用了标准 PKCS7 或忘了 ZeroPadding** → `200/97B「解析包异常」`，那是载体层失败，不等于门已挂载。
5. **只看 errorCode 判门态** → 41050 被复用，会把 `setdefault` 的业务语义误读成"身份门挂了"。
6. **把空实现的 code:1 当成功** → 同族其它写端点存在"回 code:1 但前后读面无变化"的空实现（见 kb#571），写面必须用写前读/写后读差分。
7. **把 getFastLogin 的 session_key 当会话** → 它就是 staticToken 回显（kb#562），只能当信道阳性对照。
8. **body 只测一种形态** → 无法排除"参数驱动"的解释；至少四种形态（`{}` / 真实契约 / 占位 / 仅必填）逐字比对。

## 7. 影响边界与后续价值

- **只到业务层语义，没有写面效果**：guest 共享上下文零绑定账户（`bindalipayV3`/`bindCrypto`/`bindUserWallet` 恒 41050 封死），
  未产生任何绑定 / 默认切换 / 删除的实际写入，未升级为资金通道。零真实收款账户、全占位卡号、零资金。
- **可直接复用的收获**：
  1. 「同族已挂载端点作对照 + 404 路由阴性 + body 四形态不变性」是本族**通用的门态 census 配方**，换站 5 分钟能跑完；
  2. 门态不一致列表本身就是后续打点的优先级表：未挂门的端点一旦配上"能写进去的合法会话/能建立收款账户的路径"，
     就是资金写面的候选（例如 kb#555 的 backstage/upload guest 会话、kb#571 的 146 字段出款 DTO 规则表）；
  3. 同族已确认的门码字典：`41020` 平台门 / `41050` 试玩身份门 / `41060` 角色门 / `41080` 试玩账号不能操作 /
     `code:-2` Trial account has no privileges / `410099` 网关设备层 / `4105513` 删除权限门。
- **证伪条件**：若同一 A 态下 `setdefault` 改回 98B「试玩账号无权限」或 `RefreshGold` 改回 41020，则本判断为该节点特有配置，
  不可跨节点套用；若某 DTO 形态让这三个端点产生真实写入，则升级为资金写面（当前为零）。

## 8. 相关条目

- kb#571 `hall-api-sitecode1932-allhandler-zerocred-failopen-withdraw` —— 同族 siteCode 1932 的全 handler fail-open；
  其矩阵里 `certify/deleteAccount → 78B 4105513`、`certify/setdefault → 77B 提现账号不存在` 与本条同形，
  但该条把它读作"权限门/存在性前置"，未提出「门态挂载不一致」这一判据；本轮为不同站点、不同端点族（RefreshGold）的独立确认。
- kb#555 `hall-backstage-upload-guest-kyc-hip-presigned-sts-url` —— 同站 guest 会话能力面
- kb#595 `hall-api-yuebao-getsetting-zerocred-config-leak` —— 同站零凭据读面
- kb#562 `888go-getfastlogin-sessionkey-is-static-token-echo-not-session` —— session_key 是回显，别当会话
- kb#550 `同族博彩站群-hall-api-chipher-载体缺-content-type-application-json-产` —— 假阴性来源
- kb#584 `负面情报-同族博彩站群-hall-api-转发头与网关路由头伪造对身份门零作用` —— 别浪费时间伪造转发头