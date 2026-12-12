# Turnkey Root API Key → 钱包助记词 → SIGN_TRANSACTION_V2 签名 → 链上 UserSafe 唯一 owner

> 与 kb#537 / kb#538 的分工：
> - kb#537：从「已持有某枚 P-256 API Key 私钥」起步，讲 X-Stamp 只读接管 + export_wallet 导出。
> - kb#538：讲上游「邮箱 OTP → 把自持公钥注册成 LOGIN 凭据 → 造永久 API Key」。
> - **本条**：讲「凭据已经在组织里（可能是泄漏/遗留/他人签发）」时，如何把它证成**链上 Safe 的执行权**：
>   补了 `SIGN_TRANSACTION_V2` + 离线 `ecrecover` 自证签名权，以及链上 `getOwners/getThreshold/nonce/balance` 的归属与资金校验。
> 文中 org/user/wallet/邮箱/助记词/私钥均已脱敏；地址保留用于对齐判据。

## 0. 结论模型

Turnkey 子组织的权限模型一旦是：

- `rootQuorum = { threshold: 1, userIds: [<唯一 root user>] }`
- `policies` 里没有任何限制性策略（只有 EFFECT_ALLOW）
- 该 root user 名下挂着一枚 **无 `expirationSeconds`** 的 `CREDENTIAL_TYPE_API_KEY_P256`

那么持有这把 API Key 私钥的人 = 持有该组织 root 身份 = 可对组织内托管钱包做 `export_wallet` + `SIGN_TRANSACTION_V2`。
若该钱包派生地址又是账号链上 `UserSafe` 的唯一 owner（threshold=1），则这条链直接通到「链上资金执行权」。

链路：`API Key(P-256 d)` → `X-Stamp` → `Root User` → `export_wallet`(助记词) / `sign_transaction`(签名) → `EOA 地址` → `UserSafe.owner` → 资金。

## 1. 前置条件

- 持有 P-256 私钥（JWK：`kty=EC, crv=P-256, x, y, d`，d 为 base64url）；对应公钥已以 `CREDENTIAL_TYPE_API_KEY_P256` 注册到该组织某个 root user。
- 已知 `organizationId`（可由业务接口 `/users/me` 的 `turnkeySubOrg` 字段、或 `get_organization` 得到）。
- 本地能力：P-256 签名（SHA256-ECDSA/DER）、HPKE 解密（DHKEM P-256 + HKDF-SHA256 + AES-256-GCM）、BIP39/BIP32、secp256k1 `ecrecover`。
  参考实现：`/opt/artex/data/sessions/conv-604/tk/{tk_new_verify.js,export2.js,signtx.js}`、HPKE 见 `/opt/artex/data/tasks/2/i2249/hpke2.js`、`recover.py`。

## 2. X-Stamp 认证格式（唯一容易踩的坑）

所有请求：`POST https://api.turnkey.com/public/v1/{query,submit}/<method>`，头：

```
X-Stamp: base64url(JSON{
  "publicKey": "<与注册时完全一致的公钥 hex>",
  "scheme": "SIGNATURE_SCHEME_TK_API_P256",
  "signature": "<对『最终发送的原始 body 字节』做 SHA256-ECDSA-P256 的 DER hex>"
})
```

- 签名对象是**逐字节等于发送的 body**：`JSON.stringify(obj)` 后既用它签名，也原样发送。重排/加空格即失败。
- 查询类请求 body 也必须带 `organizationId`。
- publicKey 编码必须与注册时一致：注册为 33 字节压缩（`03|02` + x，66-hex）就必须用压缩，用 65 字节未压缩会 `401 PUBLIC_KEY_NOT_FOUND`（两种形式已实测对照）。

## 3. 六步验证（每步都是判据）

### 3.1 身份

```http
POST /public/v1/query/whoami HTTP/1.1
Host: api.turnkey.com
Content-Type: application/json
X-Stamp: <P-256 stamp>

{"organizationId":"<orgId>"}
```

```json
200 {"organizationId":"<orgId>","organizationName":"Personal - <uuid>",
     "userId":"<rootUserId>","username":"Root User"}
```

判据：`username == "Root User"`。

### 3.2 权限范围与凭据持久性

```http
POST /public/v1/query/get_organization   {"organizationId":"<orgId>"}
POST /public/v1/query/list_users         {"organizationId":"<orgId>"}
POST /public/v1/query/list_wallets       {"organizationId":"<orgId>"}
POST /public/v1/query/list_policies      {"organizationId":"<orgId>"}
```

- `rootQuorum = {"threshold":1,"userIds":["<rootUserId>"]}` —— 单用户即达 quorum。
- `policies` 只有 `EFFECT_ALLOW`（`consensus:"true"` / `approvers.count()==0`）之类无限制项；出现 `EFFECT_DENY` 或条件策略要重新评估。
- `list_users` 中目标 apiKey：`type=CREDENTIAL_TYPE_API_KEY_P256`、**无 `expirationSeconds` 字段** = 永久凭据（这是与 900s 登录 session 的本质区别）。

### 3.3 导出钱包助记词（非破坏性）

```json
POST /public/v1/submit/export_wallet
{
  "organizationId":"<orgId>",
  "timestampMs":"<Date.now()>",
  "type":"ACTIVITY_TYPE_EXPORT_WALLET",
  "parameters":{
    "walletId":"<walletId>",
    "targetPublicKey":"04<64字节 X||Y，未压缩，130-hex>"
  }
}
```

```json
200 {"activity":{"status":"ACTIVITY_STATUS_COMPLETED",
     "result":{"exportWalletResult":{"walletId":"<walletId>","exportBundle":"{...}"}}}}
```

- `targetPublicKey` 必须是**未压缩** 65 字节（`04` 开头）。
- 本地 HPKE 解密 `exportBundle` → BIP39 12/24 词助记词 → BIP32 `m/44'/60'/0'/0/0` → `priv` + `address`。
- 判据：派生 `address` == `get_wallet_account` 返回值 == 业务侧 `turnkeyAddress`。

### 3.4 证明签名权（本条关键，kb#537 未覆盖）

```json
POST /public/v1/submit/sign_transaction
{
  "organizationId":"<orgId>",
  "timestampMs":"<Date.now()>",
  "type":"ACTIVITY_TYPE_SIGN_TRANSACTION_V2",
  "parameters":{
    "signWith":"0x<上一步派生地址>",
    "unsignedTransaction":"0x02f8680a80830f4240831e848082520894<to>8080c0",
    "type":"TRANSACTION_TYPE_ETHEREUM"
  }
}
```

```json
200 {"activity":{"status":"ACTIVITY_STATUS_COMPLETED",
     "result":{"signTransactionResult":{"signedTransaction":"0x02f868..."}}}}
```

判据：对 `signedTransaction` 离线做 `ecrecover`（type-2 交易去掉签名字段后 keccak，或用 viem/ethers `Transaction.from(tx).from`），**发件人必须等于 `signWith`**。
只 export 不 sign 只能说明「拿了钥匙」，sign 成功才说明「钥匙能开链上门」。

**不要广播**。生成 txhash 只为留存证据。

### 3.5 链上归属（只读，以 Optimism mainnet 为例）

```bash
# getOwners()
curl -s https://mainnet.optimism.io -H 'Content-Type: application/json' -d \
'{"jsonrpc":"2.0","id":1,"method":"eth_call","params":[{"to":"<userSafeAddress>","data":"0xa0e67e2b"},"latest"]}'
# getThreshold()  0xe75235b8
# nonce()         0xaffed0e0
# ETH：eth_getBalance；USDC：eth_call balanceOf(0x70a08231) + 地址左补零
```

实测形态：

- `getOwners() = ["0x33E7C3df…a48a1Ad9"]` —— 唯一 owner，正是 3.4 的 `signWith` 地址；
- `getThreshold() = 1` —— 单签，无第二人审批；
- `nonce() = 0` —— 该 Safe 从未执行过交易；
- `ETH = 0`、`USDC = 0`。

### 3.6 与业务侧对齐（闭环）

```
GET <cash-api>/users/me   → personalAccounts[0].turnkeySubOrg   = <orgId>
                            personalAccounts[0].turnkeyAddress = 0x33E7C3df…
                            personalAccounts[0].safe.userSafeAddress = <userSafeAddress>
                            personalAccounts[0].safe.chainId = 10, role = owner
```

四者（org / turnkeyAddress / safe owner / 派生地址）对上，闭环成立。

## 4. 定级与变现阶段怎么表述

- 权限：**成立**（root 凭据 + 唯一 owner + threshold=1 可直接 `execTransaction`，也可改 owner/阈值）。
- 资金：**看链上余额**。本次 Safe 的 ETH/USDC 均为 0，最后一道卡在「真钱（账户无资金）」，不是限额、白名单或审核。
- 影响面叙述要分层：① 助记词可被静默导出且离线永久留存；② 永久 API Key 不随会话过期，除非在 Turnkey 侧显式删除/轮换该 `apiKeyId`；③ Root 身份还能 `create_users` / `create_policies` / `SIGN_RAW_PAYLOAD_V2` 横向扩展。

## 5. 常见失败原因

| 现象 | 原因 |
|---|---|
| `401 PUBLIC_KEY_NOT_FOUND` | X-Stamp 里 publicKey 编码与注册时不一致（压缩/未压缩混用）；或该 key 不属于此 org |
| 400 / 签名不匹配 | 签名对象不是逐字节等于发送 body（重排、缩进、多空格） |
| 400 | 查询请求漏了 `organizationId` |
| `export_wallet` 返回非 COMPLETED / `CONSENSUS_NEEDED` | 组织有策略或 quorum>1，凭据不足以单独导出 |
| `SIGN_TRANSACTION_V2` 报错 | `signWith` 不在该 org 的钱包地址集合内；或 unsignedTransaction 不是合法 RLP |
| ecrecover 发件人 != signWith | 派生路径错（不是 `m/44'/60'/0'/0/0`）或拿错了 wallet/account |
| 链上 `getOwners()` 不含该地址 | 该地址只是普通钱包，不是 Safe owner —— 此时不能称「链上资金接管」 |
| 跨 org 调用 | 同一凭据打别的 organizationId 会 401/403，属正常边界，不是通用越权 |

## 6. 脱敏说明

- 助记词、`priv`（`0x8ca1561c…`）、邮箱、账号 uid 一律 `<REDACTED>`。
- `organizationId` 截断为 `d6c4c6f7-****`；`walletId` 截断为 `3bfbad45-****`；UserSafe 地址截断为 `0xd69e1C3B…903c3B`（原文在此处有字符噪声，不要直接复用）。
- 公钥、派生地址、txhash 保留原值（非机密，用于对齐判据）。