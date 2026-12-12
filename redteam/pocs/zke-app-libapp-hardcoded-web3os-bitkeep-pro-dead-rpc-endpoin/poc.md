# zke App 硬编码 Ethereum RPC 端点 web3os.bitkeep.pro —— 根域已注销、可抢注接管

## 0. 结论与适用面

- **现象**：交易所 App（包名 `com.fmine.zkeApp`，版本 6.7.6/6030039）在 `lib/arm64-v8a/libapp.so` 中把
  `https://web3os.bitkeep.pro/` 硬编码为 **Ethereum（chainId=1）** 的 RPC 负载均衡端点之一（列表第 2 项）。
- **风险**：`bitkeep.pro` 根域已不在 `.pro` 注册局数据库，当前任何人都能注册并配置 `web3os` 子域 →
  成为该钱包的 RPC 提供方，可返回伪造的链状态 / 余额 / gas / `eth_call` 结果，或静默丢弃交易广播。
- **性质**：客户端硬编码配置导致的**供应链域名脱手**（非服务端下发的 DApp 白名单，后者本身为空）。
- **触发条件**：需 App 的 `getNextUrl` 轮转到该端点（第 2 项）或主 RPC（infura）故障时才会实际使用；
  非"注册即全网立刻被劫"。
- **严重度**：medium（品牌/信任 + 潜在链状态欺骗，无直接立足点可留）。

## 1. 前置条件

1. 目标官方 Android 包可获取（`com.fmine.zkeApp` 6.7.6，Flutter AOT，未加壳到读不到字符串）。
2. 工具：`unzip`、`strings`（或 `blutter` 出 asm）、`dig`、`curl`、可选 `jq`。
3. 只需出网 **53/443**，零凭据。
4. **红线**：全程只读。**不要注册、不要认领、不要向疑似脱手域发任何 HTTP**——那是对外副作用，超出常规 RoE。

## 2. 静态：证明这是钱包 RPC 端点（而非死常量）

```bash
# 解包后直接在 so 里找串
unzip -o <app>.apk -d apk
strings -a apk/lib/arm64-v8a/libapp.so | grep -i 'web3os.bitkeep.pro'
# 本目标命中："https://web3os.bitkeep.pro/"（libapp.strings.txt 第 25089 行）
```

Flutter 包用 blutter 得 asm，确认它在 **RPC URL 列表构造**处被引用：

```bash
# blutter_out/asm/**/*.dart 中检索
grep -rn 'web3os.bitkeep.pro' blutter_out/asm/
grep -rn 'No RPC URLs found for chainId' blutter_out/asm/
```

本目标命中（hwSequenceDownloadMsg.dart，偏移 0x15be248）：

```
0x15be248  r16 = "https://web3os.bitkeep.pro/"
```

同处可见 chainId `"1"` 的 RPC 列表：

| # | URL |
|---|---|
| 1 | infura mainnet |
| 2 | **https://web3os.bitkeep.pro/** |
| 3 | https://eth626892d.jccdex.cn |

并由 `hwLoadBalancingUsedWrapper.getNextUrl` 轮转/故障转移（错误串 `"No RPC URLs found for chainId: "`）。
**判据**：同列表兄弟项都是公开 RPC、且有轮转逻辑 → 该串确为网络层 RPC 端点，而不是 UI/文案常量。

对照（增强说服力）：同结构下 Polygon / BSC 的项分别是 `polygon-rpc.com`、`bsc-dataseed1.binance.org`，
同样是公开 RPC —— 说明这个槽位本来就是"公共 RPC 列表"。

## 3. 判域名是否真脱手（三条互相独立的路）

### 3.1 注册局 RDAP（.pro → Identity Digital）

```bash
curl -sS -D - 'https://rdap.identitydigital.services/rdap/domain/bitkeep.pro'
# HTTP 404 {"errorCode":404,"title":"Object not found"}

# 正控：同端点已知存在的域必须是 200，排除端点故障
curl -sS -o /dev/null -w '%{http_code}\n' 'https://rdap.identitydigital.services/rdap/domain/google.pro'   # 200
```

### 3.2 递归 + 权威双路 DNS

```bash
dig +short A bitkeep.pro @1.1.1.1
# 无答案；header 里 status: NXDOMAIN，授权段 SOA: pro. a0.pro.afilias-nst.info

# 直接问 TLD 权威，确认无委派
dig +norec bitkeep.pro NS @a0.pro.afilias-nst.info
# status: NXDOMAIN
```

两路都 NXDOMAIN = 根域在 TLD 无委派，与 RDAP 404 互证。
（只做递归一路容易把"解析器缓存/被拦"误判为已脱手，必须补权威一路。）

### 3.3 证书透明日志看历史归属与易手时间

```bash
curl -sS 'https://crt.sh/?q=bitkeep.pro&output=json' | jq -r '.[].not_after' | sort -u | tail
```

本目标：21 张唯一证书。
- 2022-07-24 首张 = 真实 `bitkeep.pro`（LE R3）→ 历史上确属 BitKeep 相关方；
- 2024-08 起出现 `ww25.bitkeep.pro` / `ww25.web3os.bitkeep.pro` 及 CN=`mirow.info` 等**停放网络**证书；
- 最后 `not_after = 2025-07-01`，此后无新证书 → 已被改为停放、随后彻底释放。

## 4. 排除"服务端会覆盖客户端常量"的假阳性

硬编码域只有在**客户端实际采用**时才算风险。本目标对应的配置下发接口为空：

```bash
curl -sS -X POST 'https://appapi.zke.com/web3/v1/dapp/list' \
  -H 'Content-Type: application/json' \
  -H 'exchange-client: app' \
  --data '{"type":"1","page":"1","pageSize":"20","time":"1795046803738","sign":"<按 App 签名算法算出的 sign>"}'
# 200 {"code":"0","data":{"count":0,"list":[]}}
```

补充观察（同为背景证据，非独立漏洞）：
- 带自控 App token 再打一次，仍为空；
- `type` 取 2–4 → `data:null`；
- `/web3/v1/shortcut/list`、`/web3/v1/banner/list` 的 `httpUrl` 全为空串。

**判据**：下发列表为空 ⇒ 客户端 libapp.so 里的常量就是 App 实际使用的 DApp/RPC 配置来源。

## 5. 完整判定表

| 检查 | 成立表现 | 不成立表现 |
|---|---|---|
| 静态语义 | 该串位于 chainId→RPC URL 列表、有 getNextUrl 轮转 | 只出现在文案/分享链接 |
| RDAP | 404 Object not found | 200（已注册，或 pendingDelete 中） |
| 递归 DNS | NXDOMAIN | 有 A/AAAA |
| TLD 权威 DNS | NXDOMAIN（无 NS 委派） | 有 NS 记录 |
| CT 历史 | 曾属真实持有方、后转停放、现在无新证书 | 最近仍有新签证书（仍在用） |
| 服务端下发 | 对应配置接口为空/不存在 | 服务端有值且覆盖客户端 |

六项全中 → 可判"根域可抢注、子域可接管"。任一项反转（RDAP 200 / 子域解析到受信任基础设施 / 该串仅非网络用途）
则本结论不成立。

## 6. 常见失败原因（本类判定的坑）

1. **只信 RDAP 不查 DNS**：注册局 404 也可能只是接口限流/路径写错；必须配正控域（google.pro）与权威 NS 两路。
2. **只做递归查询**：本地/公共解析器缓存或上游拦截会给出误导结果，权威侧 `+norec` 才是硬证据。
3. **把"有证书历史"当"仍属同一方"**：2024 年后的 `ww25.*`、CN=无关停放域名的证书说明域名已易手，
   不能用来证明它仍归原厂。
4. **忘了看服务端是否下发覆盖**：很多 App 把这类列表服务端化了，硬编码只是兜底；不核对下发接口会把
   兜底常量误报成实际生效配置。
5. **误判触发面**：列表第 N 项只在轮转/主节点故障时生效，写报告时要说明"非即时全量劫持"，否则严重度虚高。
6. **真去注册域名验证**：绝对不要。注册/认领/向该域发请求都属于对外副作用，只做只读判定。

## 7. 修复建议（如需给客户）

- 从客户端移除第三方已脱手的 RPC 端点，改用自建或长期可信的 RPC；
- RPC 列表改为服务端下发 + 客户端签名校验，并加域名归属巡检；
- 对列表内所有域名做周期性 RDAP/NXDOMAIN 监控，脱手即下架；
- App 侧对 RPC 响应做交叉校验（多端点取多数）以降低单点欺骗影响。