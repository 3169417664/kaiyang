# aeget.com 钱包 OAuth 新契约（2026-11-04）

## 结论
`POST /uc/p/oauth/wallet/nonce` 与 `/uc/p/oauth/wallet/valid` 现要求 body 带 `publicKey`，但：
- `publicKey` **只做非空校验**：`0x1`、`zzzz`、另一把私钥对应的公钥、`0x04`+65字节、大写 hex、`0x03` 错点 全部返回 `code=0`；
- 完全缺该字段才回 `{"code":-1,"msg":"invalid_publicKey"}`；
- 验签仍只做 `ecrecover(signature) == publicAddress`，`message` 与 nonce 下发的随机值无关、nonce 不消费，同一签名可无限重放；
- 只认 EIP-191 personal_sign；EIP-712 typed-data 签名回 `wallet_sign_error`。

## 最小复现（源站直连）
```bash
# TLS1.3 会挂起，必须 --tlsv1.2 --tls-max 1.2；本机 DNS 到 aeget.com 可能超时，用 --resolve
C='curl -sS -k --noproxy "*" --tlsv1.2 --tls-max 1.2 --resolve aeget.com:443:47.237.193.252'
H='-H platform:web -H lang:zh-CN -H Tenantid:4 -H Content-Type:application/x-www-form-urlencoded'
$C $H -X POST --data 'publicKey=0x1' https://aeget.com/uc/p/oauth/wallet/nonce
# → {"code":0,"msg":"success","data":"<6位随机>"}
$C $H -X POST \
  --data 'message=probe-fixed&publicAddress=0x1eA3A3E202715167E2831c513aD1B10F8bcF4374&signature=<EIP191(probe-fixed)>&publicKey=0x1' \
  https://aeget.com/uc/p/oauth/wallet/valid
# → {"code":0,"msg":"success","data":{"verified":true,"token":"<JWT sub=ThirdWalletToken>"}}
```
签名用 eth_account：`acct.sign_message(encode_defunct(text="probe-fixed")).signature.hex()`。

## 判据与对照
- 正向：`code=0`、`data.verified=true`、JWT payload `sub=ThirdWalletToken`（exp 300s，内层 `user.uuid` 按地址恒定）。
- 重放：同 message+signature 第二次仍 `code=0`。
- 阴性对照（证明验签执行）：换 `publicAddress=0x1111…`、签名翻转 1 位、或改 EIP-712 签名 → `{"code":-1,"msg":"wallet_sign_error"}`。

## 局限
- 第三跳 `POST /uc/p/third/login {token,loginType=WALLET}` 仍回 `Third-party login is temporarily unavailable`；
- 该 token 对 `/uc/u/*`（`Authorization: Bearer` 或 `Cookie: token=`）仍被 403 前缀墙拦，无身份价值。

## 对 kb#603 的修正
kb#603 的打法仍有效，但**必须补 `publicKey` 字段（任意非空串）**；其"常见失败原因"里"publicKey 必须是 64 字节 X||Y"在当前部署不成立。