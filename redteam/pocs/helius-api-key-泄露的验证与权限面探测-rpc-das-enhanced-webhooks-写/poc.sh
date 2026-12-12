#!/bin/bash
# K=<helius api key>
R="https://mainnet.helius-rpc.com/?api-key=$K"
# 1) RPC 有效性
curl -s "$R" -H 'Content-Type: application/json' -d '{"jsonrpc":"2.0","id":1,"method":"getHealth"}'
# 2) DAS（需 DAS 权限）
curl -s "$R" -H 'Content-Type: application/json' -d '{"jsonrpc":"2.0","id":1,"method":"getAssetsByOwner","params":{"ownerAddress":"<WALLET>","page":1,"limit":1}}'
# 3) Enhanced 交易历史（批量拉流水，100/次）
curl -s "https://api.helius.xyz/v0/addresses/<WALLET>/transactions?api-key=$K&limit=100"
# 4) webhook 清单
curl -s -w ' HTTP:%{http_code}\n' "https://api.helius.xyz/v0/webhooks?api-key=$K"
# 5) webhook 写权限探测（不创建，仅触发校验）
curl -s -o /dev/null -w 'HTTP:%{http_code}\n' -X POST "https://api.helius.xyz/v0/webhooks?api-key=$K" -H 'Content-Type: application/json' -d '{}'
#    400+Helius 校验列表 => 有写权限；401 => 无
# 6) 对照：伪造 key 应为 401
curl -s -w ' HTTP:%{http_code}\n' "https://api.helius.xyz/v0/webhooks?api-key=aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
# 解析流水：/v0/addresses 返回的 accountData[].tokenBalanceChanges（mint/rawTokenAmount/userAccount）
# 注意 spl-token-2022 的转账在 tokenTransfers 字段里常为空，必须用 tokenBalanceChanges 汇总
