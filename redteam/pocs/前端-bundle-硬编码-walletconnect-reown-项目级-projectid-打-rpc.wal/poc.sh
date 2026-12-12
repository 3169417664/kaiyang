# 前端 bundle 硬编码 WalletConnect/Reown projectId —— 定位、验活与影响边界

## 0. 一句话结论
dApp 前端（Reown AppKit / WalletConnect 集成）把项目级 `projectId` 明文写进构建产物。
该 id 是 WalletConnect Cloud 的**真实项目凭据**：把它当 query 参数打到
`rpc.walletconnect.org/v1/`，可以匿名为该项目配额/计费做链上 JSON-RPC 调用；
网关不校验 Origin 时，还能冒充该 dApp 发起 WalletConnect 会话（实测见 §3.3）。
**不影响用户资金/私钥**：通用面 low；确认 Origin 未绑定、可冒名时为 medium。

实例台账（两例，均已 finding_checks.verdict=verified）：
- 例1 task#278：dev 与 test 两套构建中同一 id（项目级），真 id 200 / 全零 401。
- 例2 task#289：单套生产构建 `index.ed158a7b.js`（1,232,632B）内明文
  `x="<REDACTED>",E={name:"AppKit",description:"AppKit Example",url:"https://reown.com/appkit",...}`
  —— metadata 仍是 AppKit 默认示例；主域已 NXDOMAIN，凭据取自归档副本。
  验活 eth_chainId=0x38 / eth_blockNumber=0x7ed4bbf；随机假 id 401；任意 Origin 仍 200。

## 1. 前置条件
- 目标前端静态资源公开可读，无需账号 / Cookie / Token；主域已死时用历史归档的 bundle 副本。
- 出口必须能访问 `rpc.walletconnect.org`：有的环境直连被墙需走平台代理，有的环境直连可通 ——
  先探明出口；反之打目标站点时必须 `curl --noproxy '*'` 直连，否则可能拿到代理页造成假阴性。
- 只读探测：一条 `eth_chainId` + 一条 `eth_blockNumber` 足够，不要用该 id 发起真实会话或做写操作。

## 2. 定位 projectId

```bash
# 2.1 首页 HTML 引用哪个主 bundle（文件名 hash 随构建变，别写死）
curl -sk --noproxy '*' -o /tmp/index.html "https://<DEV_HOST>/"
grep -oE '/assets/[A-Za-z0-9_.-]+\.js' /tmp/index.html | sort -u
# Next.js 目标改看：/_next/static/chunks/*.js；Vite 目标看 /assets/index-*.js，别漏懒加载 chunk

# 2.2 下主 bundle
curl -sk --noproxy '*' -o /tmp/app.js "https://<DEV_HOST>/assets/<BUNDLE_HASH>.js"
wc -c /tmp/app.js

# 2.3 抓 Reown AppKit 初始化点（projectId 就在同一条语句里）
grep -oE 'projectId:[^,}\)]{0,80}' /tmp/app.js
grep -nE 'new [A-Za-z_$][A-Za-z0-9_$]*\(\{networks' /tmp/app.js | head

# 2.4 兜底：bundle 里所有 32 位小写 hex，按出现次数排序
grep -oE '[0-9a-f]{32}' /tmp/app.js | sort | uniq -c | sort -rn | head
```

命中形态（压缩后仍可读）：

```js
const ta="<32位小写hex>",…,new E({networks:oa,projectId:ta})
// 例2 形态：x="<32hex>",E={name:"AppKit",description:"AppKit Example",url:"https://reown.com/appkit",icons:[...]}
```

判读：
- 认 **`projectId:` 这个键**，不要盲取第一个 32 hex（同 bundle 里还可能有 appId / relay 相关哈希）。
- 把同样的 grep 打到 test/pre/prod 各环境的主 bundle：**同值 = 项目级凭据**；
  不同值则说明按环境拆分，选 dev/test 的那一个（通常权限最松、轮换最慢）。
- 旁证：`metadata` 仍是 `name:"AppKit", description:"AppKit Example", url:"https://reown.com/appkit"`
  → 前端照模板搭的、没定制，凭据大概率也没轮换过。
- 顺手看 sourcemap 是否存在（`tail -c 100 app.js` 看 `sourceMappingURL`），有的话更容易定位初始化代码。

> 本条目不保存凭据原值。命中后把 id 填进下面的 `<PROJECT_ID>`。

## 3. 验活：阳性 + 阴性对照（缺一不算）

```bash
# 3.1 阳性：用目标自己的 id，先自证链，再取活块高
curl -sS -D /tmp/h0 -o /tmp/b0 -w 'code=%{http_code}\n' \
  -H 'Content-Type: application/json' \
  -X POST "https://rpc.walletconnect.org/v1/?chainId=eip155:56&projectId=<PROJECT_ID>" \
  --data '{"jsonrpc":"2.0","id":1,"method":"eth_chainId","params":[]}'
cat /tmp/b0
# 期望：HTTP 200 {"jsonrpc":"2.0","id":1,"result":"0x38"}   ← 0x38 = 56 = BSC

curl -sS -D /tmp/h1 -o /tmp/b1 -w 'code=%{http_code} size=%{size_download}\n' \
  -H 'Content-Type: application/json' \
  -X POST "https://rpc.walletconnect.org/v1/?chainId=eip155:56&projectId=<PROJECT_ID>" \
  --data '{"jsonrpc":"2.0","id":1,"method":"eth_blockNumber","params":[]}'
cat /tmp/b1
# 期望：{"jsonrpc":"2.0","id":1,"result":"0x7ed4bbf"}   ← 十六进制块号

# 3.2 阴性对照：同长度随机/全零假 id，其余完全不变（二者任取其一）
curl -sS -D /tmp/h2 -o /tmp/b2 -w 'code=%{http_code}\n' \
  -H 'Content-Type: application/json' \
  -X POST "https://rpc.walletconnect.org/v1/?chainId=eip155:56&projectId=deadbeefdeadbeefdeadbeefdeadbeef" \
  --data '{"jsonrpc":"2.0","id":1,"method":"eth_blockNumber","params":[]}'
cat /tmp/b2
# 期望：HTTP 401
# {"status":"FAILED","reasons":[{"field":"authentication","description":"We failed to authenticate your request"}]}

# 3.3 绑定面判定：阳性请求原样加一个第三方 Origin
curl -sS -D /tmp/h3 -o /tmp/b3 -w 'code=%{http_code}\n' \
  -H 'Content-Type: application/json' -H 'Origin: https://evil.example' \
  -X POST "https://rpc.walletconnect.org/v1/?chainId=eip155:56&projectId=<PROJECT_ID>" \
  --data '{"jsonrpc":"2.0","id":1,"method":"eth_blockNumber","params":[]}'
cat /tmp/b3
# 仍 200 → 未做 Origin/域名白名单：任意第三方可用该 id 消耗配额、以该项目身份建 AppKit/Relay 会话
# 403/401 → 有绑定，只剩配额面
```

判据（三条同时成立）：

1. **真 id 200 / 假 id 401**：同一接口、同一请求体，差异只能来自 id 本身的有效性 —— 排除「接口零鉴权」。
2. **结果是活块高**：`result` 是合法 hex，隔几十秒再取一次数值变大 —— 排除静态回放/缓存。
3. **（可选）多环境同值**：dev 与 test 两份构建里 id 一致 —— 说明是项目级凭据而非某次构建的临时值。

## 4. 失败时的常见原因

| 现象 | 原因 | 处置 |
|---|---|---|
| 真 id 也 401 | 抠错值：取到了 appId/relay 哈希而不是 `projectId:` 的值 | 按 `projectId:` 键取；把候选 32hex 逐个试 |
| 真 id 也 401（确认取值正确） | 项目方已轮换/吊销该 id | 换其他环境构建里的 id；或记 negative |
| 401 与 403 混杂、回包是代理页 / TLS EOF | 走到了本机或平台 HTTP 代理（打 rpc 需要代理，但代理可能改写/拦截） | 换出口重试；确认 `http_proxy` 环境变量 |
| 400 invalid chainId | chainId 没写成 CAIP-2 | 必须 `eip155:56`(BSC) / `eip155:1`(ETH)，写裸 `56` 会 400 |
| 200 但 `result: null` | 方法或参数问题 | 换 `eth_blockNumber` / `eth_chainId` 复测 |
| 打目标站点所有 bundle 都 404 | 走了代理 / 域名需要 Host 直连，或主域已 NXDOMAIN | `--noproxy '*'`，必要时 `--resolve` 到源站 IP；主域已死则改用归档副本 |

## 5. 可利用面与边界（定级口径）

**可做（低成本、只读优先）：**
- 用该项目配额调用 WalletConnect Blockchain API / Relay，**计入项目方计费 / 消耗免费额度**；
- Origin 未绑定（§3.3 返回 200）时，用该 projectId **冒充该 dApp 发起 WalletConnect 会话**
  （pairing），可用于钓鱼/社工，或污染 dApp 的连接日志冒名。

**不可做 / 不该做：**
- 拿不到用户私钥、助记词，不能动用户资金；
- 不要对会话面做批量探测，不要用该 id 推送真实交易；
- 报告里不要把「能建会话」写成「能签名/能转账」。

**定级：**
- 仅配额盗用 + 理论冒名、未验 Origin → **low**；
- 实测带第三方 Origin 仍 200（无域名绑定，第三方可直接冒用项目身份）→ **medium**；
- 拿到私钥/助记词/可签名能力才谈 high/critical。

## 6. 换目标怎么套（通用化）

1. **认框架**：bundle 里出现 `@reown/appkit`、`@walletconnect/*`、`WalletConnectModal`、`new <X>({projectId:` → 立刻 grep `projectId:`；
   Next.js 目标先看 `/_next/static/chunks/*.js`，Vite 目标看 `/assets/index-*.js`，别忘了懒加载 chunk。
2. **横向比环境**：dev / test / staging / prod 各取一份构建，同值即项目级。
3. **同类第三方凭据同一套判据**：真值 200 + 假值 401/403 + 活值随时间变化；
   再加一条「换 Origin 是否仍放行」判断绑定面。
   同库可参考：Chainstack 项目级 RPC key（前端 chunk）、1inch API key（GitHub 公开仓库）、
   Google Maps Static key（`AIza` 开头）、Telegram Bot Token —— 都是「公开静态资源里抠出来的第三方凭据」。
4. **主域已死**：目标 NXDOMAIN 时不要就此放弃，去历史任务归档 / Common Crawl / wayback 找当年的 bundle 副本，
   凭据是第三方 SaaS 侧的，站点下线不等于凭据失效（例2 即此路径）。
5. **不要越界**：第三方凭据只做只读验活与配额面举证，不替客户消耗额度做批量请求。