# 交易所 / 金融类站点 HTTPS 安全基线：一次判定与复现

> TLS 部分的完整套件枚举与阴性对照见 KB 条目 `tls-legacy-protocol-static-rsa-cbc-accepted`（openssl+nmap 双工具法）；
> 纯 HSTS/响应头缺失的判定见 `<target>-主文档缺失-hsts-与全部常见安全响应头...` 与 `clickjacking-missing-xfo-csp-frame-ancestors-console`。
> 本条是「交易所上线基线」四合一速查，判据集中在一处，便于横向比价多家交易所。

## 0. 前置条件

- 目标 443 可直连。**本机/平台 mitm 代理会 EOF 或代答 TLS**，curl 一律 `--noproxy '*'`，python `requests` 用 `trust_env=False`。
- `openssl` 1.1.1+ / 3.x。OpenSSL 3 必须显式 `@SECLEVEL=0`，否则 TLS1.0/1.1 在客户端就被拒，会误判为「服务端不支持」。
- 多 A 记录要逐个边缘 IP 复测，CDN 集群可能出现单节点漂移。
- 全程零凭据、只读 GET/HEAD，串行 ≥1s。

## 1. 旧协议是否仍被接受

```bash
T=<target>
echo | openssl s_client -connect $T:443 -servername $T -tls1 \
  -cipher 'ALL:@SECLEVEL=0' 2>&1 | grep -E 'New, |Protocol  *:|Cipher  *:'

echo | openssl s_client -connect $T:443 -servername $T -tls1_1 \
  -cipher 'ALL:@SECLEVEL=0' 2>&1 | grep -E 'New, |Protocol  *:|Cipher  *:'
```

判据：出现 `New, TLSv1.0, Cipher is ...` / `Protocol  : TLSv1.0`（1.1 同理）即成立。
注意首行 `New, ...` 与下方 `Protocol` 字段可能不一致，两行都要看。

## 2. TLS1.2 是否保留静态 RSA + CBC（无前向保密）

```bash
echo | openssl s_client -connect $T:443 -servername $T -tls1_2 \
  -cipher 'AES128-SHA:@SECLEVEL=0' 2>&1 | grep -E 'Protocol  *:|Cipher  *:'
echo | openssl s_client -connect $T:443 -servername $T -tls1_2 \
  -cipher 'AES256-SHA:@SECLEVEL=0' 2>&1 | grep -E 'Protocol  *:|Cipher  *:'
```

判据：`Protocol: TLSv1.2` / `Cipher: AES128-SHA` ⇒ 服务端支持 `TLS_RSA_WITH_AES_128_CBC_SHA`（静态 RSA 密钥交换，无 PFS）。
完整套件面用 nmap 交叉验证：

```bash
nmap -Pn -p 443 --script ssl-enum-ciphers --script-timeout 120s $T
```

解读要点：
- `TLSv1.2` 段若只剩 `TLS_RSA_WITH_AES_*`（GCM/CBC）而无任何 `TLS_ECDHE_*` → 全站无 PFS，比单纯旧协议更重。
- `least strength: A` 只说明没有 NULL/EXPORT/RC4 这类 F 级套件，不代表合规。
- **必做阴性对照**（报告里证明范围不夸大）：

```bash
for c in 'RC4:@SECLEVEL=0' '3DES:@SECLEVEL=0' 'EXPORT:@SECLEVEL=0' \
         'NULL:@SECLEVEL=0' 'aNULL:@SECLEVEL=0' 'MD5:@SECLEVEL=0'; do
  printf '%-14s ' "$c"
  echo | openssl s_client -connect $T:443 -servername $T -cipher "$c" 2>&1 \
    | grep -E 'alert|Cipher is' | head -1
done
```

常见形态：全部 `sslv3 alert handshake failure: SSL alert number 40` → 属于「旧协议 + 静态 RSA 残留」，不是加密栈全开。
同时确认 TLS1.3 正常（`Cipher is TLS_AES_256_GCM_SHA384`），排除「整体降级到旧栈」的误判。

## 3. HSTS 与关键安全响应头

```bash
curl -sS --noproxy '*' -k -L -D - -o /dev/null https://$T/
# 逐项计数（0 = 缺失）
curl -sS --noproxy '*' -k -L -D - -o /dev/null https://$T/ \
  | tr -d '\r' | awk 'BEGIN{IGNORECASE=1}
    /^strict-transport-security:/{a=1} /^content-security-policy:/{b=1}
    /^x-frame-options:/{c=1} /^x-content-type-options:/{d=1}
    /^referrer-policy:/{e=1} /^permissions-policy:/{f=1}
    END{printf "HSTS:%d CSP:%d XFO:%d XCTO:%d RP:%d PP:%d\n",a,b,c,d,e,f}'
```

判据：任一项为 0 即该基线项不合格。
- 缺 HSTS + 80→443 有 301：首访仍可被 SSL-strip 降级（301 只保护已升级后的会话）。
- 缺 XFO 且 CSP 无 `frame-ancestors`：可被任意站点 iframe 嵌入 → 点击劫持。
- 缺 `X-Content-Type-Options: nosniff` / `Referrer-Policy`：MIME 嗅探与 Referer 泄露面。

## 4. Cookie 标志

同一次 curl 的 `Set-Cookie` 逐条看：

```
set-cookie: acw_tc=...;path=/;HttpOnly;Max-Age=1800        ← 边缘追踪 Cookie，无 Secure/SameSite（影响低，但要列）
set-cookie: lan=en-us; Path=/; SameSite=lax                ← 无 Secure/HttpOnly
```

判据：业务会话 Cookie 缺 `Secure` → 降级/明文场景可被窃取；缺 `HttpOnly` → XSS 可直接读；缺 `SameSite` → CSRF 面。
非会话 Cookie 至少要求 `Secure; SameSite`。

## 5. 证书链顺带核验（区分「配置弱」与「证书错」）

```bash
echo | openssl s_client -connect $T:443 -servername $T 2>/dev/null \
  | openssl x509 -noout -subject -issuer -dates
```

证书链完好（Verify return code: 0）不代表传输配置合规，两者分开写。

## 6. 本靶标实测回显（供对照）

```
# ① TLS1.0 / 1.1 均可握手
$ echo | openssl s_client -connect www.<target>:443 -servername www.<target> -tls1 -cipher 'ALL:@SECLEVEL=0'
New, TLSv1.0, Cipher is ECDHE-RSA-AES128-SHA
    Protocol  : TLSv1.0
    Cipher    : ECDHE-RSA-AES128-SHA
（-tls1_1 同理 Protocol: TLSv1.1）

# ② TLS1.2 接受静态 RSA + CBC
$ ... -tls1_2 -cipher 'AES128-SHA:@SECLEVEL=0'
Protocol: TLSv1.2 / Cipher: AES128-SHA
$ ... -tls1_2 -cipher 'AES256-SHA:@SECLEVEL=0'
Protocol: TLSv1.2 / Cipher: AES256-SHA

# ③ 响应头
HTTP/2 200
strict-transport-security: 缺失  content-security-policy: 缺失
x-frame-options: 缺失            x-content-type-options: 缺失
referrer-policy: 缺失            permissions-policy: 缺失
set-cookie: acw_tc=...;Path=/;HttpOnly;Max-Age=1800
set-cookie: lan=en-us; Path=/; SameSite=lax

# ④ 阴性对照：RC4/3DES/EXPORT/NULL 均被拒；TLS1.3 正常 TLS_AES_256_GCM_SHA384
#    证书 depth0 CN=www.<target> (WE1, ECDSA P-256) → depth1 WE1 → depth2 GTS Root R4，Verify return code: 0 (ok)
```

## 7. 报告口径与修复

正确表述：**允许协议降级与弱套件协商，在 MitM/可控链路条件下增大历史流量被动解密与降级暴露面（WSTG-CRYP-01）；缺失 HSTS 使首访可被 SSL-strip；缺 XFO/CSP frame-ancestors 可被 iframe 点击劫持；缺 XCTO 可被 MIME 嗅探。** 不要写成「可直接利用取数据」。

修复分三条：
1. 边缘只允许 TLS1.2/1.3；套件白名单仅 ECDHE + AEAD，移除全部 `TLS_RSA_WITH_*`。
2. 全站加 `Strict-Transport-Security: max-age=31536000; includeSubDomains; preload`；CSP 加 `frame-ancestors`，同时下发 `X-Content-Type-Options: nosniff`、`Referrer-Policy`。
3. 会话 Cookie 加 `Secure; HttpOnly; SameSite=Lax/Strict`。

## 8. 失败/误判常见原因

- 走本机或平台 mitm 代理 → 看到的是代理的 TLS 参数/伪造 502/EOF；必须 `--noproxy '*'`。
- OpenSSL 3 未加 `@SECLEVEL=0` → 本地拒绝 TLS1.0/1.1，误判「服务端不支持」。
- 未带 `-servername` → 多 vhost 边缘下发默认证书甚至握手失败，结论对错站。
- 只测一个 A 记录 → 多边缘 CDN 结论不完整，需逐 IP 复测。
- 把 nmap `least strength: A` 当合规 → A 只衡量套件强度等级，不衡量协议版本与 PFS。
- 只看首行 `New, TLSv1.0` 不看 `Protocol` 字段 → 少数实现首行与实际协商版本不一致。