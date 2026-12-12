import base64,os,json
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
K=bytes.fromhex("e39e938b342ff0849f24a079085384420c70f4aaebb4b048608a736122d751e2")
pt=json.dumps({"adIds":[999999999],"status":999999999,"randomFlag":"zzprobe"},separators=(',',':'))
n=os.urandom(12)
env=base64.b64encode(n+AESGCM(K).encrypt(n,pt.encode(),None)).decode()
print(env)  # GET /api/advertise/sync/auditTGNotify?encryptedBody=<env> -> 62B code:-1 系统繁忙