# 打法：首页渲染层的租户上下文可被 query 参数改写（零 API、零凭据）

## 适用面 / 指纹
- 多租户白标平台（博彩/游戏/电商 SaaS 均可），前端是 SPA，但**首页 HTML 由服务端模板直出**，HTML 内含 `var CONFIG = {...}`（或 `window.CONFIG`、`var __CONFIG__`）内嵌运营配置。
- 反代常见为裸机 Caddy/nginx，无 CDN；多租户共用同一套源站，按请求解析租户。
- 关键特征：该配置决定注册方式、验证码策略、充值通道与限额、金额风控分档、赠送/签到等，是「运营策略」的权威来源。

## 前置条件
- 零账号、零 Cookie、零 token、无需任何 API 请求；只需对首页发 1 个 GET（每个租户 1 发）。
- **必须直连源站**：`curl --noproxy '*'`（平台/本机代理对该类目标做 TLS 中断，会出现 000/空体/响应被改写 = 最常见假阴性）；用 `--resolve <host>:443:<origin_ip>` 钉住源站，保留正确 SNI/Host。
- 串行 ≥2s，全程只读，不要带 body、不要自定义头。

## 复现步骤

### 0) 基线：默认租户
```bash
H=<TARGET_HOST>; IP=<ORIGIN_IP>
curl -s --noproxy '*' --resolve "$H:443:$IP" -H "Host: $H" \
  "https://$H/" -o base.html -w '%{http_code}|%{size_download}\n'
md5sum base.html
grep -o 'var CONFIG' base.html | head
```
判据：200 + 大响应体（本实例 ~1.1MB），HTML 内 `var CONFIG` 存在，JSON raw_len 数万字节（本实例 60150），解析出 100+ 键（本实例 112）。

解析用「花括号深度匹配」而不是正则/`};` 截断（CONFIG 内有嵌套对象与字符串）：
```python
def cfg(path):
    h = open(path, encoding='utf-8', errors='ignore').read()
    i = h.index('var CONFIG'); j = h.index('{', i); d = 0
    for k in range(j, len(h)):
        if h[k] == '{': d += 1
        elif h[k] == '}':
            d -= 1
            if d == 0: return json.loads(h[j:k+1])
```

### 1) 核心：仅加一个 query 参数切换租户
```bash
curl -s --noproxy '*' --resolve "$H:443:$IP" -H "Host: $H" \
  "https://$H/?merchantId=<OTHER_MID>" -o t.html -w '%{http_code}|%{size_download}\n'
md5sum base.html t.html
```
判据：md5 与基线不同、content-length 变化、CONFIG 键值与基线出现业务差异（GatewayConfig 渠道列表 / SignUpMethod / MinDeposit / MinWithdraw / BankRiskConfig 等）。
本实例：`?merchantId=50333` → 200/1045255B，CONFIG raw_len 76009，渠道列表从默认租户的一套完全换成另一套自建收款渠道。

### 2) 权威性交叉验证（关键，防把「兜底回执」误判为跨租户读取）
用该租户自己的原生域名（同源站 IP）拉首页，和 `?merchantId=` 覆盖结果**只比对 CONFIG 对象**：
```bash
H2=<SIBLING_HOST>   # 与目标同后端、不同租户的原生域名
curl -s --noproxy '*' --resolve "$H2:443:$IP" -H "Host: $H2" "https://$H2/" -o native.html
# 解析两份 CONFIG，逐键比对
```
判据：identical keys = 全部（本实例 112/112），DIFFS 为空 ⇒ 覆盖值是权威配置，不是降级/默认模板。
注意：不要整文件比对——原生 Host 与覆盖页在绝对 URL/资源域上可能不同，整文件必然有差异。

### 3) 存在性 oracle（判活）
```bash
curl -s --noproxy '*' --resolve "$H:443:$IP" -H "Host: $H" \
  "https://$H/?merchantId=99999" -o /dev/null -w '%{http_code}|%{size_download}\n'
```
判据：不存在的租户返回 **200 + 0 字节空体**（不是 SPA 兜底页）。因此**不能只看 HTTP 状态码**，必须同时看 size 与 CONFIG 是否存在。
真实租户：200 + 完整 HTML + 可解析 CONFIG。

### 4) 参数契约排他性（证明是「该参数」而非缓存/巧合）
逐个只改变量、与基线比 md5：
- `?mid=<MID>`、`?tenantId=<MID>`、`?merchant=<MID>`、`/<MID>/`、`/home?mid=<MID>` → 全部应与基线逐字节相同（md5 一致）。
- `/#/?merchantId=<MID>` → hash 段不会发给服务端，必然等于基线（这是最容易误判为「参数无效」的写法）。
只有 `?merchantId=<MID>` 生效 ⇒ 输入契约唯一。

### 5) 批量提取（每租户 1 GET，串行 ≥2s）
遍历整数租户 ID，保存每个响应，解析 CONFIG 后落成表：`SignUpMethod / EmailRegister / EmailRegistration / LoginCaptcha / TelegramRegister / TelegramBotUsername / GatewayConfig 渠道名 / MinDeposit / MinWithdraw / BankRiskConfig / RandomReference / BonusConfig / CheckIn / Leaderboard`。
本实例 581+ 租户可零成本遍历；16 个抽样租户策略各不相同（SelfNoVerify / SMSWhatsAppOnlyNoReply / Off / SMSRegister 并存，MinDeposit 10~30、MinWithdraw 30~60、风控档位分桶不同）。

## 配置里的高价值字段面（实证清单，解析后直接挑这些键）

首页 CONFIG 不只是「运营开关」，逐租户可读出下列敏感面（同一接口一发生效，不必逐接口试探）：

| 键 | 泄露内容 | 利用价值 |
|---|---|---|
| `S2STriggerScript` | 第三方归因/S2S 平台的 `appToken` + `authToken` **明文**，以及各事件 `eventToken`（register / deposit） | 可直接打第三方 S2S 接口伪造事件；实测同一 `appToken` 在多个租户复用、仅 eventToken 不同 ⇒ **平台级第三方凭据**，不是单租户资产 |
| `GatewayConfig` | 全部收款渠道清单 + 每渠道 `min/order/bankRisk/amountButton/remarks/onlyShowForUserBank` + 内部渠道标识 | 仿冒充值页、渠道验证、识别自建收款地址面 |
| `DepositFee` | 每渠道手续费，可为负值（如 -0.3） | 反推渠道成本与套利空间 |
| `BankRiskConfig` | 按 `depositAmount` / `pastDepositCount` / `userTag` 的分级风控映射（0→1、50→2、100→3；VIP 1/2/3） | 精确设计「卡在阈值下」的入金序列 |
| `CheckIn` | `redeemPromotionId` / `userSpecificPromotionId` / CDN 图床直链 | 活动 ID 直接进下一层接口 |
| `Config` | `DisableRegisterBank` 黑名单（银行/渠道清单）、`TestGameUser` 测试账号列表、`AdminHandleTx` / `copyTransaction` / `WithdrawNoCent` 内部开关 | 测试账号与内部开关是后台/资金面的入口线索 |
| `ReferrerNotice` | 后台运营 SOP 原文（菜单路径、佣金设置说明）、内部图床域名 | 社工话术与内部结构测绘 |
| `ChooseCurrencyPage` | 外链备用站 | 关联资产 |

取证要点：一次 GET 就把这批键全部落盘，解析后 `jq` 只挑上面这些键，比翻 600KB~1MB 原文快得多。真实 token 值必须脱敏后再入档。

## 判据速查
| 现象 | 结论 |
|---|---|
| `?merchantId=<另一租户>` 与基线 md5 不同且 CONFIG 业务键变化 | 跨租户上下文切换成立 |
| 该 CONFIG 与该租户原生 Host 配置逐键全等 | 权威读取（非兜底） |
| `?merchantId=<不存在>` → 200/0B | 存在性 oracle，可按整数枚举 |
| 其他参数名/路径段/hash 写法 → 与基线逐字节相同 | 参数契约唯一 |
| 所有请求都 200 且同 md5 | 参数未生效或打到了缓存/错误 vhost |

## 常见失败原因
1. **走代理/CDN**：响应被 TLS 中断或被边缘改写 → 000/空体/固定错误页。先跑基线，确认 `content-length` 稳定且带 `via: 1.1 Caddy` 之类的源站头。
2. **只看状态码**：不存在的租户也是 200。必须用 `content-length + var CONFIG 可解析` 三件套判定。
3. **参数写在 hash 后**：`/#/?merchantId=` 浏览器不发 hash，服务端永远看不到。
4. **参数名猜错**：`mid/tenantId/merchant` 等一律无效，必须按字典逐名做单变量对照（与基线 md5 比）。
5. **CONFIG 解析失败**：用正则匹配 `};` 会在嵌套对象处截断，用花括号深度匹配；HTML 里若有转义/`<\/script>` 需先反转义。
6. **整文件比对**：跨 Host 覆盖页与原生页的资源 URL/埋点可能不同，只比对 CONFIG 键值。
7. **缓存**：响应应带 `cache-control: private,no-store`；若命中 CDN，加随机缓存穿透参数并复核响应头。

## 影响与定级口径
- medium：零凭据、零 API 请求（该渲染面**不进入 API 鉴权分派器**，因此不受 `/api/v1/index.php` 那类 108B "Invalid Access!" 白名单约束）即可按整数 merchantId 遍历全部租户的完整运营策略——注册/登录验证码策略、充值渠道与单笔限额、金额风控分档、入金参考号规则、赠送/签到配置，并直接读出每个租户的自建收款渠道名。
- 附带面（**升级点**）：`S2STriggerScript` / `RegisterTriggerScript` 一类首页内联脚本会带第三方 S2S/CPA 平台的 `appToken`/`authToken`/`key` 明文，且跨租户复用 = 平台级凭据；配合 `GatewayConfig` 渠道清单、`BankRiskConfig` 阈值、`TestGameUser` 测试账号，足以支撑定向社工、仿冒充值页与渠道侧验证，实际危害高于「只泄露开关」。
- 仍未泄露用户 PII / 钱包 / 资金数据、未取得任何额度或会话 ⇒ 不提高至 high。

## 语义坑（避免误判配置含义）
前端 app.js 原文区分两个键：
- `EmailRegister` = 邮箱注册开关（模板里 `if (parseInt(_.config('EmailRegister')))` 才渲染 "Register Via Email" 按钮）；
- `EmailRegistration` = 登录后强制补填邮箱（`_.config("EmailRegistration") && !playerEmail → router.goTo("changeEmail")`）。
故 `EmailRegistration=1` 不能当作「邮箱注册已开启」。