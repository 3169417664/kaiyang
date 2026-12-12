import hashlib, time, random, uuid, urllib.request, urllib.parse

SALT = "#_E7fyXru12311dddssaa"   # android /v1/api 盐
API = "https://gateway.keledge.com/transfer"

def sign(params):
    keys = sorted(params.keys(), key=lambda k: k.lower())
    s = "".join(f"{k}={params[k]}" for k in keys)
    return hashlib.sha1((s + SALT).encode()).hexdigest()

def call(apiname, extra):
    p = dict(extra)
    p["ApiName"] = apiname
    p["AppId"] = "1"
    p["deviceToken"] = uuid.uuid4().hex
    p["appVersion"] = "2"
    p["random"] = str(random.random())
    p["apiversion"] = "1.0"
    p["BridgePlatformName"] = "kezhi_android"
    p["timestamp"] = time.strftime("%Y-%m-%d %H:%M:%S", time.gmtime())
    p["Token"] = sign(p)
    url = API + apiname + "?" + urllib.parse.urlencode(p)
    return urllib.request.urlopen(url, timeout=30).read().decode()

# 枚举《自然语言处理》目录
print(call("/v1/api/tableofcontent/list", {
    "objectId": "1487745644964614144",
    "authorzieParameters": "", "parentId": "0",
    "isRecursive": "true", "getFiles": "true",
}))