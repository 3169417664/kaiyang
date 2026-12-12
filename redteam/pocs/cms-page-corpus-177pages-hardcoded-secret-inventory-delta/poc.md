# CMS 语料全量扫描：页面正文里到底有多少硬编码凭据（结果清单 + 可用性证否）

> **方法主体见 kb#27489**（怎么用零鉴权 `/page/getPage` 拉页面、正则怎么覆盖 `*_KEY` / `*_API_URL` 业务化命名、判据与失败原因）。
> 本文补**结果清单**：把扫描面从"单页定向"扩到 177 页全量语料后，命中的全部凭据形态、载体与"是否真被消费"的核对结论；
> 并追加一节 **loginUserAccessToken 的可用性实测（阴性）**，用于阻止后来者把"公开可见的 64 位 hex"直接当可用平台令牌定级。

## 0. 扫描面

- 入口：`POST https://<host>/api/v1/index.php`，`Content-Type: application/x-www-form-urlencoded`，body `module=/page/getPage&merchantId=<MID>`（不带 `pageId` 即整租户全量）
- 语料规模：**177 页** `html` 正文（含 HTML 实体化的内联 `<script>`，扫描前先 `html.unescape()`）
- 全程零凭据、只读、`curl -sk --noproxy '*'` 直连；串行 ≥2s

## 1. 命中清单（值一律脱敏）

| # | 变量 / 形态 | 命中次数 | 值形态（脱敏） | 载体 / 消费点 |
|---|---|---|---|---|
| 1 | `const HMAC_SECRET = 'sk_live_...'` | **5** | Stripe 风格 `sk_live_` + 长串 | 页面内联 JS 常量；未见服务端调用证据 |
| 2 | `const DOWNLINE_WORKER_KEY = "<REDACTED>"` | 1 | 大写+下划线+年份+`SECURE`+4 位数字（40 字符） | 请求头 `x-worker-key` → `https://its2-downline-api.<sub>.workers.dev/api/downline` |
| 3 | `const WORKER_KEY` | 1 | `<brand>-worker-<年份>`（22 字符） | 请求头 `x-worker-key` → `https://top-deposit-gateway.<sub>.workers.dev/api/monthly` |
| 4 | `const loginUserAccessToken = "eff8…a5e"` | 1（两个租户同值） | 64 位 hex（`<REDACTED>`） | 页面内联常量；**已实测无效，见 §7** |
| 5 | `var VIP_CLAIM_TOKEN = ...` | 1 | 长串 | `/vip/claimReward` 领奖链路（请求体另有 `accessid + player_id`） |
| 6 | `const LICENSE_KEY = 'GT-…'` | 1 | `GT-` + 两组 hex | 主题/插件授权码 |
| 7 | `const api_key = ...` | **24** | 多种（Google / 地图 / 统计） | 多为第三方前端 SDK 公钥，非本平台凭据 |
| 8 | `AIzaSy...`（Google API key） | 1+ | Google 标准形态 | Google Maps / reCAPTCHA 类前端用途 |

## 2. 关键核对：声明的密钥是否真被消费

**必须做，否则会把死代码当漏洞。** 做法：对每个命中变量，在同页 grep 其**使用点**：

```bash
# 供体页面已落盘为 page_<id>.html
V=DOWNLINE_WORKER_KEY
grep -nE "fetch\(|axios\.|XMLHttpRequest" page_<id>.html
grep -nE "headers\s*:\s*\{[^}]{0,200}" page_<id>.html
grep -n "$V" page_<id>.html
```

本次结论：

- `WORKER_KEY` / `DOWNLINE_WORKER_KEY` → **有真实消费点**：同页 `fetch(url, { headers: { "x-worker-key": WORKER_KEY } })`，唯一鉴权头，无签名无 cookie ⇒ 页面可见 = 密钥可用（判据同 kb#27489）。
- `HMAC_SECRET` ×5、`loginUserAccessToken`、`VIP_CLAIM_TOKEN`、`LICENSE_KEY` → **仅见声明，未见消费点**（同页无 fetch/header 引用）。其中：
  - `HMAC_SECRET` 的 5 个值分布在 5 个页面，怀疑是运营从同一模板复制粘贴时把**示例/测试值**一起带进来了 ⇒ **不能断言是可用 Stripe 密钥**（未向任何 Stripe 域发送请求，也未做任何支付验证）；
  - `loginUserAccessToken` 为 64 hex，形态像令牌，但无消费点 —— 本轮的可用性实测见 §7；
  - **5 个本地 bundle 里这些常量零消费者**——进一步支持"死代码/模板残留"判断。

## 3. 判据（本条专用）

1. 语料来自零鉴权 `/page/getPage` 全量拉取（判据见 kb#27489）；
2. 每个凭据必须标注**命中次数 + 载体页 + 是否被 fetch/header 真实引用**三列，缺一不可；
3. 只有「有真实消费点」的才可写成"可用凭据"；无消费点的只能写"疑似残留/待验证"，并且**不允许据此定级 high**；
4. 对形态像会话令牌的值，还要补一发**跨模块可用性对照**（真值 vs 64 位随机 hex，见 §7），两发同档即判不可用；
5. 第三方公钥（`api_key` ×24、`AIzaSy`）默认不计入泄露面，除非能证明其权限超出前端公开用途。

## 4. 失败常见原因

| 现象 | 原因 / 处理 |
|---|---|
| 只扫 `api_key` / `secret` / `password` → 只命中 24 个无关项 | 命名集合不对，必须加 `*_KEY` / `*_URL` / `*_TOKEN` / `LICENSE`（见 kb#27489 §2.2） |
| 扫到 `sk_live_` 就写成"支付密钥泄露 critical" | **过度定级**。先找消费点；本批 5 个 `sk_live` 全部零消费者 |
| 只取 `data[0]` | 漏页；必须遍历 `data[]` |
| html 里 `&lt;script&gt;` | 先 `html.unescape()` 再扫 |
| 000 / TLS EOF | 走了代理；改 `--noproxy '*'`（必要时 `--resolve` 锁源站） |
| 只按 `pageId` 单页拉 → 语料只有 1 页 | 只带 `merchantId` 不带 `pageId` 才返回整租户全量 |

## 5. 定级与边界

- `WORKER_KEY` / `DOWNLINE_WORKER_KEY`：**medium**（共享密钥，作用域仅排行榜读接口；伪造榜单奖励的可能性存在但未验证写入能力）——与 kb#27489 一致。
- `sk_live_*` ×5 / `VIP_CLAIM_TOKEN` / `LICENSE_KEY`：**仅记录，未定级**。缺"消费点 + 权限粒度"两项证据，任何"可支付/可领奖"的表述都不成立。
- `loginUserAccessToken`：**公开泄露成立、凭据可用性已证否**（§7）。定级 medium（信息暴露面），禁止写成"平台会话接管"。
- 所有 `*.workers.dev` 及第三方 API 域均在**授权范围外**，本轮与其来源轮次均未发送任何请求；要验证密钥权限必须先扩授权。

## 6. 与 kb#27489 的关系

同产品、同入口、同利用点 ⇒ 不新建方法论，本条仅作为其**结果清单增量**：把"单页 7 条命中"扩到"177 页全量 + 消费点核对"，并新增 `sk_live` 风格的过度定级警戒。

## 7. loginUserAccessToken 可用性实测（阴性，新增）

### 7.1 该常量在哪、长什么样

- 载体：`merchantId=10035` 的 `vip-program` 页（page `id=1644`）与 `merchantId=10223` 的 page `id=1976`，两租户逐字相同：
  ```
  const userInfoUserId="238134715";
  const loginUserAccessToken="<64 位 hex，<REDACTED>>";
  const loginUserMerchantId=10035;
  ```
- 该常量在同页**全文只出现 1 次**，同页无任何 `fetch(` / `headers:` 引用它；页面实际取数用的是浏览器 localStorage 里的**当前会员** token。

### 7.2 三步对照（零凭据、只读、串行 2.6s）

```bash
# ① 确认匿名可取
curl -sk --noproxy '*' -X POST 'https://<host>/api/v1/index.php' \
  --data 'module=/page/getPage&merchantId=10035'          # 200 SUCCESS，data 数组 37 页，第 1644 页正文含上述三元组

# ② 真 token 投一个需要会话的业务模块
curl -sk --noproxy '*' -X POST 'https://<host>/api/v1/index.php' \
  --data 'module=/users/getCredit&merchantId=10035&accessId=238134715&accessToken=<真token>'
#   → 200 / 108B  {"status":"ERROR","data":{"message":"Invalid Access!"}}

# ③ 阴性对照：同请求把 accessToken 换成 64 位随机 hex
#   → 200 / 108B  同上，逐字节同档（仅 timestamp / runTime 不同）
```

### 7.3 判据与结论

- 判据：**真 token 与随机 hex 的响应体积、status、message 完全一致** ⇒ 服务端未把该值识别为任何有效会话。
- 结论：这是**模板遗留死代码**。本条成立的部分仅为「平台级会话 token 随匿名 CMS 页面公开泄露」，**权限边界提升/运营写权限未成立**。
- 复用时注意：如果某一实例上真 token 与随机对照出现**体积/文案差异**（例如 `1234B` 的真实余额 vs `108B` Invalid Access），才说明该 token 在该实例上活着，此时再谈定级升级。

### 7.4 常见误判

| 现象 | 说明 |
|---|---|
| 只看页面里 `const loginUserAccessToken=` 就写"会话接管" | 缺少可用性对照，典型误报 |
| 用 `merchantId` 不匹配的 token 去试 | 三元组是同租户一体的，`merchantId` 要跟 `loginUserMerchantId` 一致 |
| 响应 108B 就认为"接口不存在" | `Invalid Access!` 恰恰证明 module 路由与鉴权分支都在跑 |
| 走平台代理 | 响应被改写，会把 108B/其他档次混同，造成假阴性/假阳性 |