import base64, json
from Crypto.Cipher import AES

def decrypt(path="config_data.json"):
    raw = open(path, "rb").read()
    d = base64.b64decode(raw)
    p = AES.new(b"thanks,pig4cloud", AES.MODE_ECB).decrypt(d[:len(d)//16*16]).rstrip(b"\x00")
    s = p.decode("utf-8", "replace")
    return json.loads(s[:s.rfind("}")+1])

# curl --noproxy '*' https://cfwyba-1579-ppp.oss-accelerate.aliyuncs.com/cocos/config_data.json -o config_data.json
j = decrypt()
print(j["siteCode"], j["api_domain"][:3])