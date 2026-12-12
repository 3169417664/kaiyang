# S3 泄露 AccessKeyId 的有效性 oracle + 写权限实证

## 0) 定性

桶内托管页面（仿品牌登录页 / 前端配置 / JS bundle）把**预签名 POST 策略**硬编码在源码里，等于同时泄露三样东西：

```
x-amz-credential : AKIA<REDACTED>/20261103/eu-central-1/s3/aws4_request   -> AccessKeyId + 日期 + region + service
policy           : <base64>  (内含 expiration / conditions)
x-amz-signature  : <64 hex>
```

`AccessKeyId` 是 20 位 `AKIA...`，单独泄露时看似无用（没有 SecretAccessKey 签不出请求），但可以用 **STS 的错误码差分**判它是否真实存在、是否已停用；再结合桶内**由该 credential 签名的上传产物**，可以反证它对桶具备 `s3:PutObject`。这就把「疑似密钥泄露」提升为「已确认有效且能写的凭证事件」，且全程**零写入、零破坏**。

本条目配套已有条目 `s3-anon-listbucket-hosted-phishing-presigned-post-keyid-leak`（如何从品牌域名发现桶 + 匿名列举 + 识别钓鱼页）；本条只讲拿到 AK 之后的**有效性判定与写能力取证**。

---

## 1) 前置条件

- 网络能直连 `sts.amazonaws.com:443` 与 `s3.<region>.amazonaws.com:443`；有系统代理时加 `--noproxy '*'` 或 `trust_env=False`。
- 本机时间误差 < 5 分钟（SigV4 的 `X-Amz-Date` 只容忍 ±15 分钟，超过会返回 `RequestTimeTooSkewed`，会污染判定）。
- 只需 AccessKeyId，**不需要** SecretAccessKey。
- 只做读：本方法不向目标桶写任何对象。

---

## 2) STS 存在性 oracle（核心）

原理：SigV4 验签时，AWS 先用 `Credential` 里的 AccessKeyId 去查密钥材料。

| 情形 | AWS 行为 | 返回 |
|---|---|---|
| AccessKeyId 不存在 / 已删除 | 查不到密钥材料 | `403 <Code>InvalidClientTokenId</Code>` |
| AccessKeyId 存在、Secret 不对 | 查到密钥，用真 Secret 算签名，与请求不符 | `403 <Code>SignatureDoesNotMatch</Code>` |
| AccessKeyId + Secret 都对 | 验签通过 | `200 <GetCallerIdentityResult>` |
| AccessKeyId 存在但已停用（Deactivated） | 拒绝 | `403 <Code>InvalidClientTokenId</Code>`（与不存在同码，注意区分不了） |

所以：**用该 AK + 任意随机 Secret 自签一个 STS 请求** →
`SignatureDoesNotMatch` = key 真实且启用中；`InvalidClientTokenId` = 不存在/停用。

> 反向坑：拿一个自己编的 `AKIAFAKEFAKEFAKEFAKE` 做**阴性对照**是必须的。若两者返回同一个码，说明你的签名本身写错了（见第 5 节），结论无效。

### 2.1 脚本（python3，无第三方依赖）

```python
#!/usr/bin/env python3
# akid_existence_oracle.py  --  判 AWS AccessKeyId 是否真实存在
# 用法: python3 akid_existence_oracle.py AKIA...  [AKIAFAKE...]
import sys, hashlib, hmac, datetime, urllib.request, urllib.error, re

# 随机 secret，只为触发验签失败分支；不要用任何真实值
RANDOM_SECRET = "AWS4Rand0mSecretForOracleOnly0123456789abcdef"

def _sign(key: bytes, msg: str) -> bytes:
    return hmac.new(key, msg.encode(), hashlib.sha256).digest()

def probe(ak: str, region="us-east-1", service="sts", host="sts.amazonaws.com",
          body="Action=GetCallerIdentity&Version=2011-06-15"):
    now = datetime.datetime.now(datetime.timezone.utc)
    amzdate = now.strftime("%Y%m%dT%H%M%SZ")
    datestamp = now.strftime("%Y%m%d")
    ctype = "application/x-www-form-urlencoded; charset=utf-8"
    canonical_headers = f"content-type:{ctype}\nhost:{host}\nx-amz-date:{amzdate}\n"
    signed_headers = "content-type;host;x-amz-date"
    payload_hash = hashlib.sha256(body.encode()).hexdigest()
    canonical_request = "\n".join(["POST", "/", "", canonical_headers,
                                   signed_headers, payload_hash])
    scope = f"{datestamp}/{region}/{service}/aws4_request"
    string_to_sign = "\n".join([
        "AWS4-HMAC-SHA256", amzdate, scope,
        hashlib.sha256(canonical_request.encode()).hexdigest()])
    k = _sign(("AWS4" + RANDOM_SECRET).encode(), datestamp)
    for part in (region, service, "aws4_request"):
        k = _sign(k, part)
    sig = hmac.new(k, string_to_sign.encode(), hashlib.sha256).hexdigest()
    auth = (f"AWS4-HMAC-SHA256 Credential={ak}/{scope}, "
            f"SignedHeaders={signed_headers}, Signature={sig}")
    req = urllib.request.Request(
        f"https://{host}/", data=body.encode(), method="POST",
        headers={"Content-Type": ctype, "X-Amz-Date": amzdate,
                 "Authorization": auth})
    try:
        r = urllib.request.urlopen(req, timeout=20)
        return r.getcode(), r.read().decode("utf-8", "replace")
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode("utf-8", "replace")

def verdict(ak: str):
    code, text = probe(ak)
    m = re.search(r"<Code>([^<]+)</Code>", text)
    err = m.group(1) if m else ("OK" if code == 200 else "UNKNOWN")
    if err == "SignatureDoesNotMatch":
        v = "EXISTS(启用中, Secret 未知)"
    elif err == "InvalidClientTokenId":
        v = "NOT_EXIST(不存在/已停用)"
    elif code == 200:
        v = "VALID(Secret 也正确 —— 说明 secret 已泄露, 立即停用)"
    else:
        v = f"INCONCLUSIVE({err})"
    return code, err, v, text

if __name__ == "__main__":
    candidate = sys.argv[1]
    control = sys.argv[2] if len(sys.argv) > 2 else "AKIAFAKEFAKEFAKEFAKE"
    for label, ak in (("CONTROL", control), ("TARGET ", candidate)):
        code, err, v, _ = verdict(ak)
        print(f"[{label}] {ak}  HTTP {code}  Code={err}  -> {v}")
    print("\n判读: TARGET=SignatureDoesNotMatch 且 CONTROL=InvalidClientTokenId 才算成立。")
```

### 2.2 等价请求（curl / 手搓，便于写进报告）

```http
POST / HTTP/1.1
Host: sts.amazonaws.com
Content-Type: application/x-www-form-urlencoded; charset=utf-8
X-Amz-Date: 20261112T130112Z
Authorization: AWS4-HMAC-SHA256 Credential=AKIA<REDACTED>/20261112/us-east-1/sts/aws4_request, SignedHeaders=content-type;host;x-amz-date, Signature=<用 RANDOM_SECRET 自算>

Action=GetCallerIdentity&Version=2011-06-15
```

注意 `scope` 里的 region 必须是 `us-east-1`（global endpoint），date 必须与 `X-Amz-Date` 同一天，`SignedHeaders` 与 `canonical_headers` 一一对应。

### 2.3 S3 面的同构 oracle（备用，当 STS 被封/超时时用）

同一个 AK + 随机 secret 打一个确认存在的桶：

```bash
curl -s -o - -w '\nHTTP:%{http_code}\n' \
  "https://s3.eu-central-1.amazonaws.com/<bucket>/probe-$RANDOM.txt" \
  -H 'X-Amz-Date: 20261112T130112Z' \
  -H 'Authorization: AWS4-HMAC-SHA256 Credential=<AK>/20261112/eu-central-1/s3/aws4_request, ...'
```

| 返回 | 判定 |
|---|---|
| `403 <Code>SignatureDoesNotMatch</Code>` | AK 存在（拿到密钥材料参与验签） |
| `403 <Code>InvalidAccessKeyId</Code>` | AK 不存在 |
| `403 <Code>AccessDenied</Code>` | **签名通过、权限不足** ⇒ Secret 正确（最坏情况，立刻停用） |

---

## 3) 写能力实证：用桶内产物反证 `s3:PutObject`

仅有 AK 存在还不够，要证明「这个 principal 能写品牌桶」。**不要自己写测试文件**，去读 AWS 侧的版本元数据：

```bash
# 桶必须开放 ListBucketVersions（匿名或已获得读权限）
curl -s --noproxy '*' \
  "https://s3.eu-central-1.amazonaws.com/<bucket>/?versions&prefix=i635/cap-" \
  | sed -n '1,200p'
```

实测回显形态（本案例）：

```xml
<Version>
  <Key>i635/cap-13113577-....json</Key>
  <VersionId>null</VersionId>
  <IsLatest>true</IsLatest>
  <LastModified>2026-11-03T19:09:15.000Z</LastModified>
  <ETag>"..."</ETag>
  <Size>802</Size>
  <StorageClass>STANDARD</StorageClass>
</Version>
...
```

判据（三条同时成立）。

1. 对象是在**页面 policy 生效期内**产生的（本例 policy `expiration=2026-11-10T19:07:16Z`，对象 `LastModified=2026-11-03T19:09:1x~47Z`，全部落在窗口内）。
2. 对象**键名前缀与页面里的上传字段/前缀一致**（`i635/cap-<uuid>.json` = 采集回写件），`VersionId=null` 表示非版本化桶的普通 PUT/POST 写入。
3. 对象**不是公开发布物**（APK/静态图），而是页面业务逻辑才会产生的数据文件，且大小为 800B 级的小 JSON。

这三条合起来说明：**用该 `x-amz-credential` 签名的 POST policy 成功把对象写进了品牌桶** ⇒ 对应 IAM principal 至少具备该前缀下的 `s3:PutObject`，而 `SecretAccessKey` 掌握在页面作者（钓鱼运营者）手里。这是「密钥泄露 + 桶被第三方写入」的确证，定级 high 起步。

> 严谨边界：POST policy 的授权主体就是 credential 对应的 principal；若该 key 是共享/长期 key，无法仅凭产物区分是哪个持有者写的。写报告时用「该 credential 具备 PutObject 且已被用于写入」措辞，不要写成「我们写入了」。

---

## 4) 只有 AK 时的边界（别越界，也别虚报）

| 尝试 | 结果 | 说明 |
|---|---|---|
| 匿名 `PUT /<key>`（含 `Referer` / `Origin` / `x-amz-acl: public-read` 变体） | `403 AccessDenied` | 桶不公开可写 |
| 重放页面里的预签名 POST policy | `403 SignatureDoesNotMatch`（且 `expiration` 已过 → `Request has expired`） | policy 有时效，过期即失效 |
| 用 AK + 随机 secret 打任意 S3/STS 接口 | 403 | 没有 secret 就签不出有效请求 |
| 读 `cap-*.json` 正文 | `403 AccessDenied` | 对象私有；键名/大小/时间是唯一可取证内容（含真实用户数据，正文不入库） |

结论模板：**「AK 有效 + principal 具备 PutObject + 上游产物已落盘；SecretAccessKey 未获取，未扩大到 IAM 权限」**。

---

## 5) 判据速查

|现象|判定|
|---|---|
|`<Code>InvalidClientTokenId</Code>`|AK 不存在或已停用|
|`<Code>SignatureDoesNotMatch</Code>`|**AK 存在且启用**，Secret 不对|
|`<Code>InvalidAccessKeyId</Code>`（S3）|AK 不存在（S3 与 STS 错误码不同名，别混）|
|`<Code>AccessDenied</Code>` 而非验签错误|签名通过 ⇒ Secret 正确，风险最高|
|`<Code>RequestTimeTooSkewed</Code>` / `Signature expired`|本机时钟偏移，校准后重跑|
|`<Code>InvalidSignatureException</Code>`|签名串拼错（scope/date/signedheaders），先修脚本|
|`200` + `<GetCallerIdentityResult>`|Secret 也泄露了，直接走 IAM 应急|
|`?versions` 返回对象时间落在 policy 窗口内且前缀一致|该 credential 已实际写入桶（PutObject 确证）|

## 6) 常见失败原因

- **只改 AK 不改 date**：`X-Amz-Date` 与 `Credential` 里的 datestamp 不同日 → 签名错，误判为 key 不存在。
- **region 写错**：STS global endpoint 必须 `us-east-1`；写 `eu-central-1` 会得到格式类错误而非存在性差分。
- **body 参与签名但没发**：`POST` 的 payload hash 必须 `sha256(body)`，且发的 body 与算的一致；发送时空 body 会 `SignatureDoesNotMatch` —— **这正是最容易被误读成「key 存在」的假阳性来源**。所以阴性对照不可省。
- **代理改写**：企业代理加 `Content-Length`/改 `Host` 不影响签名字段，但会缓存 403；`--noproxy '*'` 复测。
- **把 `<Code>InvalidClientTokenId</Code>` 读成「key 有效」**：签名字典里它是失败码，含义是「凭证不存在」。
- **只凭页面 `x-amz-credential` 就下结论**：可能页面发布时间早于 key 轮换；必须跑 oracle 复核。
- **桶开了 versioning**：`VersionId` 会是 UUID 而不是 `null`，判据改成看 `IsLatest` 与时间窗口。

## 7) 取证与处置口径

- 输出的 IAM 主体、桶名、对象键名做脱敏；`cap-*.json` 里是真实用户凭据，只记键名/大小/时间。
- 交付给甲方：AK 前缀 + 末四位 + 判定结果 + 首次可见写入时间 + 建议动作（**停用/轮换该 AccessKeyId + 追查签出该 policy 的进程/账号**）。
- 页面属于品牌滥用时，删页面不能替代轮换密钥——页面下线，key 依然有效。