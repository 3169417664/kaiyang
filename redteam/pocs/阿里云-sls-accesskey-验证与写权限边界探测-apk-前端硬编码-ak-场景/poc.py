#!/usr/bin/env python3
# 阿里云 SLS 凭据验证 + 写权限边界探测（脱敏模板）
# 关键坑：
# 1) STS GetCallerIdentity 的 Version 要用 2015-04-01；传 2015-05-01 会返回 InvalidVersion。
# 2) SLS LOG 签名：StringToSign = METHOD\n + MD5(body).hexdigest().upper() + \n + Content-Type + \n + Date + \n + CanonicalizedLOGHeaders + CanonicalizedResource
#    CanonicalizedLOGHeaders 只含 x-log-* 头（小写键排序，k:v\n）；CanonicalizedResource 只含路径（不含 query）。
# 3) logstore 存在性检查先于 AK 校验：伪造 AK 对已存在 logstore 返回 401 "AccessKeyId not found"，
#    对不存在返回 404 LogStoreNotExist —— 这既是坑（不能用 404 判授权），也是无凭据枚举 logstore 名的 oracle。
# 4) PutLogs 的 RAM action 名是 log:PostLogStoreLogs；资源 = project/<proj>/logstore/<ls>。
# 5) 只做 canary 写入；不要测试 DeleteLogStore / UpdateLogStore / Split shard（可能真实破坏生产）。
import base64, hashlib, hmac, os, time, uuid
import requests

REGION = "ap-southeast-1"
AK, SK = "LTAI5tXXXXXXXXXXXXXX", "XXXXXXXXXXXXXXXXXXXXXXXX"
PROJ, LS = "<project>", "<logstore>"
S = requests.Session()

def identity():
    from urllib.parse import quote
    enc = lambda s: quote(str(s), safe="~")
    p = {"Action": "GetCallerIdentity", "Version": "2015-04-01", "Format": "JSON",
         "AccessKeyId": AK, "SignatureMethod": "HMAC-SHA1", "SignatureVersion": "1.0",
         "SignatureNonce": uuid.uuid4().hex,
         "Timestamp": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())}
    q = "&".join(f"{enc(k)}={enc(v)}" for k, v in sorted(p.items()))
    sts = "GET&%2F&" + enc(q)
    sig = base64.b64encode(hmac.new((SK + "&").encode(), sts.encode(), hashlib.sha1).digest()).decode()
    r = S.get("https://sts.aliyuncs.com/?Signature=" + enc(sig) + "&" + q, timeout=25)
    print("STS", r.status_code, r.text[:400])

def vint(x):
    o = b""
    while True:
        b, x = x & 0x7f, x >> 7
        o += bytes([b | 0x80]) if x else bytes([b])
        if not x:
            return o

def pblen(f, d): return vint((f << 3) | 2) + vint(len(d)) + d

def pbvar(f, v): return vint((f << 3) | 0) + vint(v)

def loggroup(markers, topic, source, ts=None):
    ts = ts or int(time.time())
    out = b""
    for m in markers:  # keys 固定，value 放唯一 marker
        c = pblen(1, b"artex_probe_marker") + pblen(2, m.encode())
        out += pblen(1, pbvar(1, ts) + pblen(2, c))
    return out + pblen(3, topic.encode()) + pblen(4, source.encode())

def sls(method, path, body=b"", ctype=None, params=None):
    date = time.strftime("%a, %d %b %Y %H:%M:%S GMT", time.gmtime())
    h = {"x-log-apiversion": "0.6.0", "x-log-bodyrawsize": str(len(body)),
         "x-log-signaturemethod": "hmac-sha1", "Date": date}
    md5 = ""
    if body:
        md5 = hashlib.md5(body).hexdigest().upper()
        h["Content-MD5"] = md5
        h["Content-Type"] = ctype or "application/json"
    canon = "".join(f"{k.lower()}:{v}\n" for k, v in sorted(h.items()) if k.lower().startswith("x-log-"))
    sts = f"{method}\n{md5}\n{ctype or ''}\n{date}\n{canon}{path}"
    h["Authorization"] = "LOG %s:%s" % (AK, base64.b64encode(
        hmac.new(SK.encode(), sts.encode(), hashlib.sha1).digest()).decode())
    h["Accept"] = "application/json"
    r = S.request(method, f"https://{PROJ}.{REGION}.log.aliyuncs.com{path}",
                  headers=h, data=body or None, params=params, timeout=25)
    print(method, path, r.status_code, r.headers.get("x-log-requestid"), (r.text or "")[:300])

if __name__ == "__main__":
    identity()
    sls("GET", "/logstores")                                  # 期望 401 log:ListLogStores
    sls("GET", f"/logstores/{LS}")                            # 期望 401 log:GetLogStore
    sls("GET", f"/logstores/{LS}/index")                      # 期望 401 log:GetIndex
    body = loggroup(["canary-" + os.urandom(8).hex()],
                    "probe-" + os.urandom(4).hex(), "pentest")
    sls("POST", f"/logstores/{LS}/shards/lb", body, "application/x-protobuf")  # 200 = 写权限成立
    # 批量证明：loggroup([...100 markers...]) 单请求仍 200