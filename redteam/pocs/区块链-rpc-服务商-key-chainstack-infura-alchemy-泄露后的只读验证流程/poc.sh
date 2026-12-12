#!/bin/bash
# 用法: bash rpc_check.sh "https://bsc-mainnet.core.chainstack.com/<key>"
U="$1"
call(){ curl -sS --noproxy '*' -m 30 -X POST "$U" -H 'Content-Type: application/json' -d "$1"; echo; sleep 2; }
call '{"jsonrpc":"2.0","id":1,"method":"eth_chainId","params":[]}'
call '{"jsonrpc":"2.0","id":1,"method":"net_version","params":[]}'
call '{"jsonrpc":"2.0","id":1,"method":"web3_clientVersion","params":[]}'
call '{"jsonrpc":"2.0","id":1,"method":"eth_blockNumber","params":[]}'
call '{"jsonrpc":"2.0","id":1,"method":"eth_accounts","params":[]}'          # 非空=节点托管私钥，影响升级为可转账
call '{"jsonrpc":"2.0","id":1,"method":"personal_listAccounts","params":[]}'  # 开放=可签名，最危险
call '{"jsonrpc":"2.0","id":1,"method":"admin_nodeInfo","params":[]}'         # -32601=管理面关闭
call '{"jsonrpc":"2.0","id":1,"method":"txpool_status","params":[]}'
call '{"jsonrpc":"2.0","id":1,"method":"eth_sendRawTransaction","params":["0x00"]}'  # -32600=方法开放可广播
# 平台 API 边界确认（Chainstack）
curl -sS --noproxy '*' -m 20 -H "Authorization: Bearer <key>" https://api.chainstack.com/v1/projects
# 链上资源核实（示例：USDT balanceOf）
call '{"jsonrpc":"2.0","id":1,"method":"eth_call","params":[{"to":"<USDT>","data":"0x70a08231000000000000000000000000<ADDR_NO_0x>"},"latest"]}'