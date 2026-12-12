# Differential probe summary (25 single-shot requests, 2026-11-12)
URL=https://api.web3fund.top/api/admin/login/challenge
CTRL=0xA6Ba3bd768Ca9803651324c4795BEbc9f234293c
ADMIN=0x5A00f9fD6dC9C468444DfC38fb9E02396cC394E0
# baseline/controls
curl -s -o - -w '%{http_code} ' -H "Content-Type: application/json" --data-binary "{\"address\":\"$ADMIN\"}" $URL   # 200 / 434B success:true
curl -s -o - -w '%{http_code} ' -H "Content-Type: application/json" --data-binary "{\"address\":\"$CTRL\"}"  $URL   # 403 / 46B Wallet not allowed
# results: lowercase / ws / \u0000 -> same sha256 d72261d6...
#  0X prefix / len39 / len43 / 5k / num / bool / null / all injection payloads -> 400 / 50B Invalid wallet address
#  array / object -> 400 Spring BadRequest (no stack)
#  duplicate key {"address":CTRL,"address":ADMIN} -> 200 (Jackson keeps last) - not a bypass
