#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
S3 长期凭据 -> 私有桶 KYC 素材库 权限面测绘（task#36 / finding 841 复现脚本）
用法:
  export AWS_AK='<REDACTED>'
  export AWS_SK='<REDACTED>'
  python3 s3probe.py <bucket> <region> [prefix]
本机有 TUN/全局代理时先 unset 代理变量，或确认 boto3 走直连。
"""
import os, sys, json, boto3
from botocore.config import Config
from botocore.exceptions import ClientError

AK = os.environ["AWS_AK"]
SK = os.environ["AWS_SK"]
BUCKET = sys.argv[1] if len(sys.argv) > 1 else "my-pri-res"
REGION = sys.argv[2] if len(sys.argv) > 2 else "ap-southeast-1"

s3 = boto3.client("s3", aws_access_key_id=AK, aws_secret_access_key=SK,
                  region_name=REGION, verify=False,
                  config=Config(signature_version="s3v4", retries={"max_attempts": 3}))

def step(name, fn):
    try:
        r = fn()
        print(f"[OK ] {name}: {json.dumps(r, ensure_ascii=False)[:400]}")
        return True
    except ClientError as e:
        print(f"[ERR] {name}: {e.response['Error']['Code']} {e.response['Error'].get('Message','')[:150]}")
    except Exception as e:
        print(f"[ERR] {name}: {type(e).__name__} {str(e)[:150]}")
    return False

# ---- Step 1 身份判活 ----
sts = boto3.client("sts", aws_access_key_id=AK, aws_secret_access_key=SK,
                   region_name=REGION, verify=False)
ident = sts.get_caller_identity()
print("[IDENT]", {k: ident[k] for k in ("Account", "Arn", "UserId")})

# ---- Step 2 顶层分区 ----
r = s3.list_objects_v2(Bucket=BUCKET, Delimiter="/", MaxKeys=50)
print("[TOP-LEVEL PREFIXES]", [p["Prefix"] for p in r.get("CommonPrefixes", [])])
print("[SAMPLE KEYS]", [o["Key"] for o in r.get("Contents", [])][:10],
      "IsTruncated=", r.get("IsTruncated"))

# ---- Step 3 量化（只计数，不下载）----
def count_prefix(prefix, page_size=1000, max_pages=50):
    n, pages, tok = 0, 0, None
    while pages < max_pages:
        kw = dict(Bucket=BUCKET, Prefix=prefix, MaxKeys=page_size)
        if tok: kw["ContinuationToken"] = tok
        r = s3.list_objects_v2(**kw)
        n += r.get("KeyCount", 0); pages += 1
        print(f"  {prefix} page{pages}: KeyCount={r.get('KeyCount')} truncated={r.get('IsTruncated')} total={n}")
        if not r.get("IsTruncated"): return n, False
        tok = r.get("NextContinuationToken")
    return n, True   # True = 仍 truncated（数量下界）

for p in ("faces/", "idCards/"):
    total, more = count_prefix(p)
    print(f"[SCALE] {p} >= {total} objects, still_truncated={more}")

# ---- Step 4 读验证（挑非 PII 小对象）----
try:
    o = s3.get_object(Bucket=BUCKET, Key="images/4c534bfbf1a14423a21c996fca312b8e.png")
    body = o["Body"].read()
    print("[GET_OK]", {"len": len(body), "head": body[:8].hex(), "ct": o.get("ContentType")})
except ClientError as e:
    print("[GET_ERR]", e.response["Error"]["Code"])

# ---- Step 5 写 / 删边界 ----
probe = "zzprobe-manual/harmless-write-test.txt"
print("[PUT]", step("put_object", lambda: s3.put_object(Bucket=BUCKET, Key=probe, Body=b"harmless write test")))
print("[PUT-READBACK]", step("get_object(probe)", lambda: {"body": s3.get_object(Bucket=BUCKET, Key=probe)["Body"].read().decode()}))
print("[DELETE]", step("delete_object", lambda: s3.delete_object(Bucket=BUCKET, Key=probe)))

# ---- Step 6 桶级权限旁证 ----
for name, fn in [
    ("GetBucketLocation", lambda: s3.get_bucket_location(Bucket=BUCKET)),
    ("GetBucketVersioning", lambda: s3.get_bucket_versioning(Bucket=BUCKET)),
    ("GetBucketAcl", lambda: s3.get_bucket_acl(Bucket=BUCKET)),
    ("GetBucketPolicy", lambda: s3.get_bucket_policy(Bucket=BUCKET)),
]:
    step(name, fn)

# 通用 SigV4 手工请求参考（无需 boto3 时）：
#   GET  https://<BUCKET>.s3.<REGION>.amazonaws.com/?list-type=2&max-keys=10&encoding-type=url
#   签名: SigV4, service=s3, region=<REGION>
#   前缀枚举: /?list-type=2&prefix=faces/&max-keys=1000   -> 200 + <ListBucketResult> 即成立
#   对象读取: /faces/<18位身份证号>_<ts>.jpg -> 200 + image/jpeg
#   权限拒绝: DELETE 同名对象 -> 403 AccessDenied s3:DeleteObject