#!/usr/bin/env bash
# Solana 程序 upgrade authority 单钥判定（全只读：getAccountInfo / getSignaturesForAddress）
# 用法: PROG=<program_id> bash solana_upgrade_authority.sh
# 铁律: 必须直连，curl 一律 --noproxy '*'；走 mitm 代理会改写 JSON-RPC → 假阴性/假阳性
set -u
RPC="${RPC:-https://api.mainnet-beta.solana.com}"
PROG="${PROG:-DZap2PiqsWoMcoF3Bwpmy5NfWxRMQWDXzKvWaiwnKa3z}"
UA="${UA:-Mozilla/5.0}"

rpc() { # $1=method  $2=params(JSON 数组)
  curl -sS --noproxy '*' --max-time 25 -A "$UA" \
    -H 'Content-Type: application/json' \
    -d "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"$1\",\"params\":$2}" "$RPC"
}

echo '=== [1] program 账户：是否由 bpf-upgradeable-loader 托管 ==='
PROG_JSON=$(rpc getAccountInfo "[\"$PROG\",{\"encoding\":\"jsonParsed\",\"commitment\":\"confirmed\"}]")
echo "$PROG_JSON" | head -c 1200; echo
# 判据: result.value.data.parsed.info.program == "bpf-upgradeable-loader"
#       result.value.owner == "BPFLoaderUpgradeab1e11111111111111111111111"
#       result.value.executable == true
# 否则: immutable / 非可升级 loader → 本条不适用，别硬套

echo '=== [2] programdata 账户：upgrade authority ==='
PDATA=$(echo "$PROG_JSON" | python3 -c '
import sys,json
v=json.load(sys.stdin)["result"]["value"]
print(v["data"]["parsed"]["info"]["programData"])
')
echo "PROGRAM_DATA=$PDATA"
# 注意: 一律从 [1] 的 parsed.info.programData 现取，不要抄死值
#      （材料里该地址曾出现被外部字符串污染的形态，硬编码会直接查错账户 → 假阴性）
PD_JSON=$(rpc getAccountInfo "[\"$PDATA\",{\"encoding\":\"jsonParsed\",\"commitment\":\"confirmed\"}]")
echo "$PD_JSON" | python3 -c '
import sys,json
v=json.load(sys.stdin)["result"]["value"]
i=v["data"]["parsed"]["info"]
print("authority =", i.get("authority"))
print("lamports  =", v.get("lamports"))
'
# 判据: authority 非空 → 程序可升级，该地址即唯一升级者
#       authority 为 null → 已 immutable（单钥结论不成立）

echo '=== [3] authority 是否多签/时间锁 ==='
AUTH=$(echo "$PD_JSON" | python3 -c '
import sys,json
print(json.load(sys.stdin)["result"]["value"]["data"]["parsed"]["info"].get("authority") or "")
')
if [ -z "$AUTH" ]; then echo 'authority 为 null：程序不可升级'; exit 0; fi
AUTH_JSON=$(rpc getAccountInfo "[\"$AUTH\",{\"encoding\":\"jsonParsed\",\"commitment\":\"confirmed\"}]")
echo "$AUTH_JSON" | python3 -c '
import sys,json
v=json.load(sys.stdin)["result"]["value"]
print("owner      =", v["owner"])
print("executable =", v["executable"])
print("data       =", v["data"])
print("lamports   =", v["lamports"])
print("space      =", v.get("space"))
'
# 判据(单钥成立): owner == 11111111111111111111111111111111（System Program）
#                executable == false
#                data == ["","base64"]（无程序、无 multisig 状态）
# 对照: Squads 多签程序（v4 SMPLecH…/v3 SQDS4ep…）的 owner 不是 System Program
#       owner 若是多签程序 → 单钥结论不成立

echo '=== [4] 程序是否仍活跃 ==='
rpc getSignaturesForAddress "[\"$PROG\",{\"limit\":1}]"
# 判据: result[0].err == null 且签名较新 → 程序在用

# 本次实例关键值（仅作对照，复测请以实时响应为准）：
#   program        DZap2PiqsWoMcoF3Bwpmy5NfWxRMQWDXzKvWaiwnKa3z
#                  parsed.info.program=bpf-upgradeable-loader, space=36,
#                  executable=true, owner=BPFLoaderUpgradeab1e11111111111111111111111
#   upgrade auth   6GDDFgi9oRTWJF8TG2cod5iUmJXVJkq1kDmX5sEQEAaa
#                  owner=11111111111111111111111111111111, executable=false,
#                  data=["","base64"], lamports=111033458
#   最新签名        23aZff8WnC6xnCCd7gUJRrdouRLyH7ujsuYY4htNuWZpGbfnPvVQMdAZpMd7qNZ86J9KU4gRn2G6djWGUWwWnqJS
#                  slot 468549263, err=null