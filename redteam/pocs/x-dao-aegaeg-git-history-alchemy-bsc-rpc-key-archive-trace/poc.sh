# 公开仓库 git 历史硬编码的 Alchemy BSC 主网 Key：从历史提交挖出 → 验活 → 判归档/tracing 能力

## 适用面与前提
- 目标为 Web3 DApp / 交易所前端，官方代码仓库 public（本例：`github.com/<org>/<repo>`）。
- key 曾在历史提交里硬编码，后改为 env 注入；**当前 main 读不到，只有历史能读到**。
- 可出网访问 `https://bnb-mainnet.g.alchemy.com/v2/<key>`。
- 只读利用：Alchemy 托管节点，key 不携带账户私钥（`eth_accounts` 恒为 `[]`），不能直接转账。

## 1) 全量克隆（不要 --depth 1）
```bash
git clone --mirror https://github.com/<org>/<repo>.git repo.git
cd repo.git
# 看目标文件的历史
git log --all --format='%h %ad %s' --date=short -- src/web3/bsc-read-client.ts
# 输出形如：de172f0e 2026-07-03 rpc
git show de172f0e:src/web3/bsc-read-client.ts | grep -iE 'alchemy|http\('
# 命中形态：transport: http('https://bnb-mainnet.g.alchemy.com/v2/<REDACTED_ALCHEMY_KEY>')
```

更抗改名/删文件的两种挖法：
```bash
# a. 按字符串内容反查提交（已知某段 URL 片段时最快）
git log --all --oneline --find-object=$(git hash-object -w <(echo -n "https://bnb-mainnet.g.alchemy.com/v2/"))
# b. 全历史 grep，覆盖 .env / ts / js / json
git grep -nE 'alchemy\.com/v2/|ALCHEMY|RPC_URL|rpc_urls' $(git rev-list --all) \
  | grep -viE '://github|<your|example' | sort -u | head -50
# c. 看某个分支的当前文件（常常已换成注入，作为对照）
git show main:env/prod.env 2>/dev/null | grep -niE 'alchemy|thirdweb|walletconnect'
```

## 2) 逐个 key 验活（不要互相代证）
```bash
KEY='<REDACTED_ALCHEMY_KEY>'
U="https://bnb-mainnet.g.alchemy.com/v2/$KEY"
curl -sS -m 20 -X POST "$U" -H 'Content-Type: application/json' \
  -d '{"jsonrpc":"2.0","id":1,"method":"eth_chainId","params":[]}'
```
判据：
- `HTTP 200 {"result":"0x38"}` = key 有效且绑定 BSC 主网（56）。
- `HTTP 403 {"error":{"message":"RBAC: access denied"}}` = 该 key 已失效/被吊销（同仓 `env/prod.env` 里另一把即此状态，必须单独判）。
- 401/429 分别对应 key 错误与配额耗尽，别混为一谈。

## 3) 判能力档位（决定影响面，全部只读）
```bash
# 3.1 存活高度
curl -s -X POST "$U" -H 'Content-Type: application/json' \
  -d '{"jsonrpc":"2.0","id":2,"method":"eth_blockNumber","params":[]}'
# {"result":"0x7ea99e4"} → 132,816,356

# 3.2 归档档位：查一个很早的块（本例 48,000,000）
curl -s -X POST "$U" -H 'Content-Type: application/json' -d '{
  "jsonrpc":"2.0","id":3,"method":"eth_getLogs",
  "params":[{"address":"0xdb9b1e94b5b69df7e401ddbede43491141047db3",
             "fromBlock":"0x2dc6c00","toBlock":"0x2dc6c64"}]}'
# 200 且返回数组（可为 []）＝ 归档可用；若报 "missing trie node"/"history pruned" 则只有 recent 档

# 3.3 trace 档位（注意块范围上限）
curl -s -X POST "$U" -H 'Content-Type: application/json' -d '{
  "jsonrpc":"2.0","id":4,"method":"trace_filter",
  "params":[{"fromBlock":"0x2dc6c00","toBlock":"0x2dc6cff"}]}'   # 256 块
# 1000 块：error -32602 "Block range too large; currently limited to 500 blocks"
# 500 块：返回完整 traces → tracing 档位已开，分批即可覆盖任意历史区间

# 3.4 单笔模拟/追踪（callTracer），可直接读合约内部调用
curl -s -X POST "$U" -H 'Content-Type: application/json' -d '{
  "jsonrpc":"2.0","id":5,"method":"debug_traceCall",
  "params":[{"to":"0xe766023f5a0fa6ce91b9f98D327771437DfcA077","data":"0x18160ddd"},
            "latest",{"tracer":"callTracer"}]}'
# 200 返回 {from,to,input,output,type}（本例为 totalSupply 调用的 trace 与 output）
```

## 4) 影响边界（写报告时分开写）
- **实锤**：公开仓库历史泄露 key；key 今日仍有效；具备 BSC 归档读链 + `eth_getLogs` 历史区间 + `trace_filter`（≤500 块/次）+ `debug_traceCall`。
- **可用面**：免费替代付费归档/tracing 节点；可对任意 BSC 地址做全历史流水、内部调用、事件日志定向取数（链上监控、资金追踪、合约行为分析）；盗用目标方 Alchemy 配额/计费。
- **不成立**：不能据此签名或转账（`eth_accounts` 为空，无托管密钥）；不能改合约状态；不能伪造管理员 JWT——全历史扫描 `JWT_SECRET`/HS256 密钥/`kubeconfig`/`PROD_TOKEN` 字面值/Harbor 口令/阿里云 AK-SK 字面值/DB DSN/PEM 私钥/助记词 均 0 命中。
- **同源但另算**：同仓库当前 main 的 `.gitlab-ci-main.yml` 另有 active Cloudflare Token（受 IP 白名单限制），属独立 finding，见同库条目 id 831，勿与本条混写。
- **env 文件面**：`env/prod.env`、`env/staging.env` 长期入库 main/dev/stage，含完整生产/预发配置（另一把已失效 Alchemy key、thirdweb Client ID、WalletConnect Project ID、全量生产合约地址表）——标识类信息，不构成直接接管。

## 5) 常见失败原因
- **只 `--depth 1` 或只看 raw.githubusercontent 的 main**：当前树已改成 env 注入，必然漏报；必须 `--mirror` + 全历史。
- **拿旧提交里的 key 直接当"有效"**：同仓多把 key 状态不同，必须逐把 `eth_chainId`；403 `RBAC: access denied` 即失效。
- **trace_filter 一次开大区间**：>500 块报 `-32602 Block range too large`，按 500 块分批，别误判 tracing 未开。
- **用代理假象判死**：本机有 mitm 代理时，POST 正常；若遇 TLS 中断/代理页，先 `--noproxy '*'` 直连复测，直连失败 ≠ key 无效。
- **把 JSON-RPC 读能力写成"可转账"**：`eth_accounts` 非空才可能；Alchemy 节点该值恒空。
- **高频刷同一 key**：会触发 429 配额限速，串行 ≥1s，长区间查询用分批而非并发。