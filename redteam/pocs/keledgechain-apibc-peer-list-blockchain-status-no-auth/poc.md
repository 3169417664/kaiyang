# 知传链区块链 API apibc.keledgechain.com 完全免鉴权（X_Public_Token 后端不校验）

## 前置条件
- 目标：https://apibc.keledgechain.com/（知传链 / keledgechain 区块链 API）
- 无需任何账号、登录态、Cookie、签名头。直接发请求即可读取数据。
- 前端本应每次请求构造 X_Public_Token（AppId=780694405458691148，签名=SHA1(按参数名排序的 k=v 串 + 盐)），但后端根本不校验，可完全省略签名。

## 复现命令（已实测：2026-11-11 本机 worker curl 直连）

### 1) 读取共识节点清单（免任何签名）
```
curl -sk 'https://apibc.keledgechain.com/peer/list?type=Consensus&isEnabled=true'
```
判据：HTTP 200，body 为
`{"Data":[{4 个共识节点对象，含 Id/PublicKey/SeedPublicKey/Name/Address/Type/Enabled...}]}`
示例节点公钥：PublicKey=0206161749cfcef32aa0f95afa3150a2b1dfed46be78224385f9324b0e6196b7e5，SeedPublicKey=027a6e2be5c899edb1165ca0bf32d967acab1ddad0930cc02e53066e9f35e4c36e

### 2) 读取链状态与全量数据标志（免签名，POST）
```
curl -sk -X POST 'https://apibc.keledgechain.com/blockchain/status' \
  -H 'Content-Type: application/x-www-form-urlencoded' -d 'a=b'
```
判据：HTTP 200
`{"Data":{"BlockchainHeight":1469427,"LatestBlockHash":"efe24a1d22b6a79335d9d5b4f1a2b53deaf809d5d14757edbc3ea4ade58d19f5","TransactionCount":14637988,"StageTransactionCount":0,"NodeCount":4,"IsFullNode":true,"ContainsFullData":true},"Success":true,"Code":200}`

### 3) 证明 X_Public_Token 校验不存在（附错误 token 仍返回）
```
curl -sk 'https://apibc.keledgechain.com/peer/list?type=Consensus&isEnabled=true&X_Public_Token=deadbeef&X_Public_AppId=780694405458691148'
```
判据：HTTP 200，与无 token 请求返回完全一致（说明后端未校验签名，鉴权门形同虚设）。

## 判据总结
- 无签名请求与带错误 token 请求返回数据完全一致 → 后端不校验 X_Public_Token。
- peer/list、blockchain/status 等端点均无需登录态即可读取链状态、共识节点公钥清单、区块高度、交易总量、全量数据标志等敏感信息。

## 失败时的常见原因
- 目标子域不对：确认是 apibc.keledgechain.com，而非 manageapi / gateway / apiphp 等其它子域。
- 本机走了本地代理被拦截 → 用 curl --noproxy '*' 直连（或关闭本地 HTTP(S) 代理）。
- 该接口本身无鉴权，正常情况必然返回 200；若得到 403/502，多为代理或 DNS 解析问题，而非被鉴权拦截，需排查网络路径。