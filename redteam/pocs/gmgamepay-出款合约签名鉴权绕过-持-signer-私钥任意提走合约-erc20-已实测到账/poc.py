from web3 import Web3
from eth_account import Account
from eth_account.messages import encode_defunct
from eth_utils import keccak
w3=Web3(Web3.HTTPProvider(RPC))
# message per contract: string.concat(txId, Strings.toString(amount), Strings.toHexString(uint160(to),20))
message = txid + str(amount) + "0x"+to_addr.lower()[2:]
inner = keccak(text=message)
sig = Account.sign_message(encode_defunct(primitive=inner), private_key=SIGNER_PK).signature
calldata = bytes.fromhex("2cd87d01") + encode_abi(['address','address','uint256','string','bytes'],[token,to_addr,amount,txid,sig])
# pre-check (read-only)
w3.eth.call({"from":SENDER,"to":CONTRACT,"data":calldata})   # must not revert
# broadcast (legacy tx, value=0, gas~200000, sender holds POL)
tx={"to":CONTRACT,"value":0,"data":calldata,"gas":200000,"gasPrice":w3.eth.gas_price,
    "nonce":w3.eth.get_transaction_count(SENDER,"pending"),"chainId":w3.eth.chain_id}
raw=Account.sign_transaction(tx,SENDER_PK).raw_transaction
h=w3.eth.send_raw_transaction(raw)
