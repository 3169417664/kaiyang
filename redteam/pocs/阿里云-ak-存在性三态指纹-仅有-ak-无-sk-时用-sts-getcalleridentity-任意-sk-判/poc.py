import uuid, hmac, hashlib, base64, datetime, json, urllib.parse, urllib.request, urllib.error

def pe(s):
    s = urllib.parse.quote(str(s), safe="")
    return s.replace("+", "%20").replace("*", "%2A").replace("%7E", "~")

def sts_identity(ak, sk, timeout=15):
    p = {"Action": "GetCallerIdentity", "Version": "2015-04-01", "Format": "JSON",
         "AccessKeyId": ak, "SignatureMethod": "HMAC-SHA1", "SignatureVersion": "1.0",
         "SignatureNonce": str(uuid.uuid4()),
         "Timestamp": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")}
    q = "&".join("%s=%s" % (pe(k), pe(p[k])) for k in sorted(p))
    sts = "GET&%s&%s" % (pe("/"), pe(q))
    p["Signature"] = base64.b64encode(hmac.new((sk + "&").encode(), sts.encode(), hashlib.sha1).digest()).decode()
    url = "https://sts.aliyuncs.com/?" + "&".join("%s=%s" % (pe(k), pe(p[k])) for k in p)
    try:
        with urllib.request.urlopen(urllib.request.Request(url), timeout=timeout) as r:
            return r.status, r.read().decode()
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode()

# usage: sts_identity("LTAI...", "a"*30)  -> 404 NotFound / 400 SignatureDoesNotMatch / 400 Inactive / 200 identity
