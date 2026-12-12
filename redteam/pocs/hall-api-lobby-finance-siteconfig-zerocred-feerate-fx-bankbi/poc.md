# /hall/api/lobby/finance 新前缀零凭据下发站点级财务配置（siteCode 1565 实测）

## 一、适用面

同族博彩站群 `/hall/api` Go 微服务网关中 **backcenter 对外前缀** `/hall/api/lobby/finance/*`。
零账号；仅需匿名取站点公开静态 guest token，用于**本地派生响应解密密钥**（不是身份凭据）：

```
POST /hall/api/gohal/getSysInfo   body {}
头：content-type: application/json;charset=UTF-8 / x-data-mode: plain /
    siteCode:<n> / platformType: 5 / currency: CNY / language: zh-CN / domain:<站点配置域>
→ 200，data.token

k1 = md5(token + md5(token).hexdigest())[2:18]     # 16 字节 hex 串
IV = "5421698523412578"
算法 = AES-128-CBC；先试 PKCS7 unpad，失败再 rstrip(\x00)；密文 = 响应体裸 base64
```

固定头族：`siteCode` / `domain` / `platformType: 5` / `currency: CNY` / `language: zh-CN` / `x-data-mode: plain`
（chipher 分支：`x-data-mode: chipher` + body 为 base64 密文）。

## 二、三条零凭据可读 action

| action | 方法 | 观测 | 解密后内容 |
|---|---|---|---|
| `getSiteGuaranteeRule` | GET | 200 / 217B，带 `X-Env-backcenter-biz-lobby:0` + `x-env-backcenter-biz-finance:0` + `X-Env-backcenter-gateway-external:0` | `{"code":1,"msg":"success","data":{"createTime":1736404801,"claimSwitch":2,"feeRate":"10","showTextSwitch":0,"guaranteeType":0,"guaranteeAmount":"0","cancelMargin":1}}` |
| `getSiteCurrencyExchangeRateForOss?siteCode=<n>&queryRateType=1` | GET | 200 / 3480B，**额外带 `X-Env-backcenter-biz-upms:0`** | 数十货币对真值：`USDT_CNY="6.76"`、`BTC_TRX="420289.3042816541"`、`SOL_TRX="206.5940307147"`、`USDS_USDC="0.99988490164915532309"`、`BNB_ETH="0.2729348379"`、`TON_GRAM="18.65542968053117679551"` … |
| `getBankCurrencyAutoMappingCardNoRule` | POST | 200 / 1024B，带 lobby + finance + gateway-external | 13 条 `{firstCardNoRule, bankCode}`：`62166 / 456351 / 601382 → BOC`；`622848 / 622845 / … → ABC`（bankCode 全集仅 {ABC, BOC}） |

chipher 请求示例（银行 BIN 档）：

```http
POST /hall/api/lobby/finance/getBankCurrencyAutoMappingCardNoRule HTTP/1.1
Host: <api_domain>
siteCode: <n>
domain: <站点配置域>
platformType: 5
currency: CNY
language: zh-CN
x-data-mode: chipher
Content-Type: text/plain

<base64(AES-128-CBC({"}" , k1, IV))>
```

## 三、404 档已换新 oracle（务必重新标定）

同前缀**不存在的 action**（`getFinanceSetting` / `setting` / `financeData` / `getServerConfig` / `payTypeList` / `auditTaskPageList`，以及随机 action）一律：

```
HTTP 404 + 172B 加密空 JSON（含 "version":"v2.12.0"、"time":...）
```

**异于同族旧前缀 finance-center 的明文 9B `Not Found`。** 判"未挂载"时以这个 172B 加密档为准，不要拿旧判据套。

## 四、判据 / 反证：同一前缀内逐 action 归属不同微服务

同一批请求、同一头族，仅换 action，响应头逐条变化：

| action | 200 字节 | 响应头归属 |
|---|---|---|
| `getPayFieldOss?useType=400` | 219820B | lobby + finance + **finance-center-internal** + gateway-external（历史 6/6 稳定复现） |
| `getSiteGuaranteeRule` | 217B | lobby + finance + gateway-external |
| `getSiteCurrencyExchangeRateForOss` | 3480B | lobby + finance + **upms** + gateway-external |
| `getPayChooseBank`（POST chipher） | 172B，code:1 data:[] | 只含 lobby + gateway-external，**无 finance 头** |

⇒ 归属头随 action 变化，**排除"网关统一伪造 200 / 统一放行"**；放行是逐 action 差异化挂载。
⇒ `X-Env-backcenter-biz-upms` 是第三条微服务（upms = pig4cloud 权限模块标准命名），指向一个与本任务 Go `/hall` 面正交的 Java 后台探测面。
⇒ `/hall/api/lobby/upms/<random>` → 404/172B（只带 lobby + gateway），upms 前缀本身未挂载，不要顺着头去打。

## 五、影响（如实定级 medium）

1. **认证/鉴权前置门缺失**：无任何账号会话即被 backcenter-biz-finance 受理，返回 code:1 真实业务文档，且本前缀不经密文包装（明文 JSON）。
2. **站点级财务/风控配置真值泄露**：保证金/索赔费率 `feeRate="10"` 与 `claimSwitch` / `guaranteeType` / `guaranteeAmount` / `cancelMargin` 开关组合；全站数十货币对汇率表（含 USDT_CNY 定价与 BTC/SOL/TON 交叉盘）；13 条银行 BIN 号段→bankCode 映射（可直接用于卡类型识别与绑卡 DTO 构造）。
3. **架构信息泄露**：一次枚举即暴露该前缀内部至少分属 finance / finance-center-internal / upms 三条后端链路。
4. **边界（不放大）**：已挂载面全为**只读站点级配置**，不含任何个人数据、卡号、余额、订单、用户标识；本轮未做写操作、未绑卡、未建单。6 条 setting/审核/出款/订单类语义候选全部 404 → "后台管理入口 / 后台直接出款"在该前缀未取得新挂载面。

## 六、证伪条件
1. 三条 action 复打不再返回 code:1 与上述 data，而回落 404/172B → 挂载与泄露结论失效。
2. 6 条语义候选中任一返回非 404/172B → "该前缀无 setting/审核/出款类 action" 失效。
3. 404 档复打返回明文 9B 而非 172B 加密 JSON → 新 404 oracle 失效（需重标定归属层）。
4. `X-Env-backcenter-biz-upms` 复打不再出现 → upms 归属结论失效。

## 七、失败时的常见原因（按概率）
1. **打错域名**：用主站前端域名请求 `/hall/api/*` → SPA 404/310B 假阴性；必须用 api_domain。
2. **解密偷懒**：只做 PKCS7 会在 ZeroPadding 响应上抛异常；两只都试，并校验解出文本以 `{`/`[` 开头。
3. **key 派生错**：必须 `md5(token + md5(token).hexdigest())[2:18]`；用 `md5(token)` 或完整 hexdigest 都解不开。
4. **x-data-mode 与 body 形态不匹配**：`plain` 发明文 JSON；`chipher` 必须发 base64 密文，混用会落到参数/解密错误档。
5. **token 头填随机假值**：设备校验会拦在业务层之前；匿名场景用 `getSysInfo` 现取的静态 token。