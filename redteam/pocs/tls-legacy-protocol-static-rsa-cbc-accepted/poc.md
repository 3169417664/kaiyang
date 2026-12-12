# TLS 废弃协议 + 静态 RSA 套件：判定与复现

## 1. 结论模板

| 检查项 | 判定 | 证据 |
|---|---|---|
| 接受 TLS 1.0 | 是/否 | openssl 首行 + Protocol 字段 |
| 接受 TLS 1.1 | 是/否 | 同上 |
| 静态 RSA 密钥交换（无 PFS） | 是/否 | nmap 套件含 TLS_RSA_WITH_* |
| AES-CBC 套件 | 是/否 | nmap TLSv1.0/1.1/1.2 段 |
| 多边缘一致 | 是/否/部分 | 逐 IP 复测 |
| 强套件是否也被禁（RC4/3DES/EXPORT/NULL/aNULL/MD5） | 是（正常）/否 | 阴性对照 |
| OCSP stapling | 启用/未启用 | s_client -status |

映射：WSTG-CRYP-01（Testing for Weak Transport Layer Security）。
严重度参考：仅旧协议 + 静态 RSA → medium；若同时缺 HSTS 并允许明文 80 → 可构成降级链，升 high 需另有证据。

## 2. 完整命令序列（可直接复制）

```bash
HOST=im.wiiwju.cn   # 换成目标

# 0) 摘代理，确认直连
unset http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY

# 1) openssl 手工握手
echo | openssl s_client -connect $HOST:443 -servername $HOST \
  -tls1 -cipher 'DEFAULT:@SECLEVEL=0' 2>&1 | grep -E 'Protocol|Cipher is'
echo | openssl s_client -connect $HOST:443 -servername $HOST \
  -tls1_1 -cipher 'DEFAULT:@SECLEVEL=0' 2>&1 | grep -E 'Protocol|Cipher is'

# 2) nmap 套件枚举
nmap -Pn -p 443 --script ssl-enum-ciphers --script-timeout 120s $HOST

# 3) 逐边缘 IP 复测
for ip in $(getent ahostsv4 $HOST | awk '{print $1}' | sort -u); do
  echo "== $ip"
  echo | openssl s_client -connect $ip:443 -servername $HOST \
    -tls1 -cipher 'DEFAULT:@SECLEVEL=0' 2>&1 | grep -E 'Cipher is|Protocol'
done

# 4) 阴性对照
for c in 'RC4:@SECLEVEL=0' '3DES:@SECLEVEL=0' 'EXPORT:@SECLEVEL=0' \
         'NULL:@SECLEVEL=0' 'aNULL:@SECLEVEL=0' 'MD5:@SECLEVEL=0'; do
  printf '%-14s ' "$c"
  echo | openssl s_client -connect $HOST:443 -servername $HOST -cipher "$c" 2>&1 \
    | grep -E 'alert|Cipher is' | head -1
done

# 5) OCSP stapling
echo | openssl s_client -connect $HOST:443 -servername $HOST -status 2>&1 | grep -i ocsp
```

## 3. 本靶标实测输出（供对照）

```
$ echo | openssl s_client -connect im.wiiwju.cn:443 -servername im.wiiwju.cn -tls1 -cipher 'DEFAULT:@SECLEVEL=0'
New, TLSv1.0, Cipher is ECDHE-RSA-AES128-SHA
    Protocol  : TLSv1

$ ... -tls1_1 ...
New, TLSv1.0, Cipher is ECDHE-RSA-AES128-SHA
    Protocol  : TLSv1.1

$ nmap -Pn -p 443 --script ssl-enum-ciphers im.wiiwju.cn
| ssl-enum-ciphers:
|   TLSv1.0:
|       TLS_RSA_WITH_AES_128_CBC_SHA (rsa 2048) - A
|       TLS_RSA_WITH_AES_256_CBC_SHA (rsa 2048) - A
|   TLSv1.1:
|       TLS_RSA_WITH_AES_128_CBC_SHA (rsa 2048) - A
|       TLS_RSA_WITH_AES_256_CBC_SHA (rsa 2048) - A
|   TLSv1.2:
|       TLS_RSA_WITH_AES_128_GCM_SHA256 (rsa 2048) - A
|       TLS_RSA_WITH_AES_256_GCM_SHA384 (rsa 2048) - A
|       TLS_RSA_WITH_AES_128_CBC_SHA256 (rsa 2048) - A
|       TLS_RSA_WITH_AES_256_CBC_SHA256 (rsa 2048) - A
|       TLS_RSA_WITH_AES_128_CBC_SHA (rsa 2048) - A
|       TLS_RSA_WITH_AES_256_CBC_SHA (rsa 2048) - A
|_  least strength: A
```

解读：
- openssl 的 `Cipher is ECDHE-RSA-AES128-SHA` 是**协商结果**（客户端首选 ECDHE），不能据此说「有 PFS」；nmap 的套件清单才反映服务端**支持**的范围 —— 其中全是 `TLS_RSA_WITH_*`，即静态 RSA，**无前向保密**。
- TLSv1.2 阶段也没有任何 `TLS_ECDHE_*`：说明即使强制 TLS1.2 也无法获得 PFS。
- `least strength: A` 仅表示没有 F 级套件，不代表合规。

## 4. 阴性对照实测

RC4 / 3DES / DES / EXPORT / NULL / aNULL / MD5 全部返回：
```
sslv3 alert handshake failure: SSL alert number 40
```
→ 说明这是「旧协议 + 静态 RSA 残留」，而不是整套加密栈全开；危害定性应按前者写。

## 5. 证书信息（同一次采集，用于资产归属）

Let's Encrypt YR2 签发，CN=im.wiiwju.cn，SAN 仅 im.wiiwju.cn，RSA 2048，
有效期 2026-10-14 ~ 2027-01-12，verify code 0 (ok)。第二边缘 66.203.151.121
的证书指纹与主边缘一致 → 同一套边缘配置。

## 6. 报告写法要点

- 不要写「可被直接利用取得数据」；正确表述：允许协议降级与弱套件选择，在 MitM/中间人
  可控链路条件下增大被动解密与降级攻击面（WSTG-CRYP-01）。
- 修复建议要分两条：① 边缘禁用 TLS1.0/1.1（仅留 TLS1.2/1.3）；② 套件白名单改成仅
  ECDHE + AEAD（`TLS_ECDHE_*_GCM_*` / TLS1.3 套件），移除所有 `TLS_RSA_WITH_*`。
- 若站点 80 端口不 301 且无 HSTS，把两者合并成「降级链」写，但要有各自的独立回显。