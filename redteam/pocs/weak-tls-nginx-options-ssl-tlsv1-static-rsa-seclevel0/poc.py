# 弱 TLS 配置复现：`ssl_protocols TLSv1 TLSv1.1 TLSv1.2` + `ssl_ciphers "ALL:@SECLEVEL=0"`

## 0. 结论
部署用模板文件 `options-ssl-nginx.conf` 里写着：

```nginx
ssl_protocols TLSv1 TLSv1.1 TLSv1.2;
ssl_ciphers "ALL:@SECLEVEL=0";
```

并在生产 vhost 上实测成立：可以协商到 **TLSv1.1 + TLS_RSA_WITH_AES_128_CBC_SHA**（静态 RSA，无前向保密）；TLSv1.2 走 ECDHE 正常；RC4/EXP 套件被服务端拒绝。即：废弃协议面真实存在，但**不是「全算法」**，别声称 RC4/EXPORT 可用。

## 1. 配置来源（两条独立证据）
1. 静态：从同机 rsync 的 `letsencrypt` 模块取出 `options-ssl-nginx.conf`（取法见 KB 条目 `rsync-letsencrypt-module-le-backup-privkeys-acme-account`），原文即上面两行；同文件还有 `ssl_dhparam /etc/letsencrypt/ssl-dhparams.pem;`。
2. 动态：对生产 vhost 直接做握手探测，行为与模板一致（见下）。

配置来源 + 线上行为一致，才算「配置确实生效」。

## 2. 复现脚本（Python 3 / OpenSSL，裸 socket）

```python
import socket, ssl

TARGET_IP = "85.192.48.69"      # 换目标边缘/源站 IP
SNI       = "uploads.<DOMAIN>"  # 必须钉对 vhost
LOCAL_IP  = "192.168.1.233"     # 本机物理网卡；排除 TUN/代理代答

def probe(minv, maxv, ciphers, label):
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE
    ctx.minimum_version = minv
    ctx.maximum_version = maxv
    ctx.set_ciphers(ciphers)          # 支持 "@SECLEVEL=0" 后缀
    s = socket.socket()
    s.bind((LOCAL_IP, 0))             # 关键：绑物理网卡
    s.settimeout(10)
    s.connect((TARGET_IP, 443))
    t = ctx.wrap_socket(s, server_hostname=SNI)
    print("[%s] OK proto=%s cipher=%s" % (label, t.version(), t.cipher()))
    t.close()

# 正控 1：废弃协议 + 静态 RSA
probe(ssl.TLSVersion.TLSv1_1, ssl.TLSVersion.TLSv1_1, "AES128-SHA:@SECLEVEL=0", "TLS1.1-staticRSA")
# 正控 2：更老的 TLS1.0（模板允许）
probe(ssl.TLSVersion.TLSv1,   ssl.TLSVersion.TLSv1,   "AES128-SHA:@SECLEVEL=0", "TLS1.0-staticRSA")
# 现代基线：ECDHE（应成功，说明不是整体降级）
probe(ssl.TLSVersion.TLSv1_2, ssl.TLSVersion.TLSv1_2, "ECDHE-RSA-AES128-GCM-SHA256", "TLS1.2-ECDHE")

# 负控：RC4 / EXPORT / 3DES（本例全部 No cipher can be selected）
for c in ("RC4-SHA:@SECLEVEL=0", "EXP-RC4-MD5:@SECLEVEL=0", "DES-CBC3-SHA:@SECLEVEL=0"):
    try:
        probe(ssl.TLSVersion.TLSv1_2, ssl.TLSVersion.TLSv1_2, c, "neg")
    except Exception as e:
        print("[neg] %s -> %s" % (c, e))
```

实测输出（原样）：

```
[TLS1.1-staticRSA] OK proto=TLSv1.1 cipher=('AES128-SHA','SSLv3',128)
[TLS1.2-ECDHE]     OK proto=TLSv1.2 cipher=('ECDHE-RSA-AES128-GCM-SHA256','TLSv1.2',256)
[neg] RC4-SHA:@SECLEVEL=0     -> No cipher can be selected
[neg] EXP-RC4-MD5:@SECLEVEL=0 -> No cipher can be selected
```

## 3. 判据
- **命中**：客户端显式允许 TLS1.0/1.1 且允许 SECLEVEL=0 时，握手成功且 `t.version()` 为 `TLSv1.1`/`TLSv1`，cipher 名不含 `ECDHE`/`DHE`（静态 RSA）。
- **同时**：TLS1.2 的 ECDHE 套件仍能成功（说明是「低版本兜底」而不是整体降级）。
- **不命中**：所有套件都 `No cipher can be selected` 或只到 TLS1.2 → 配置未生效或已被修复。
- RC4/EXP 被拒时，报告口径只能是「废弃协议 + 静态 RSA 套件」，不能写「ALL 全算法可用」。

## 4. 常见失败原因
| 现象 | 原因 | 处理 |
|---|---|---|
| 全部 `No cipher can be selected` | OpenSSL 3 默认 SECLEVEL=2 拒绝 RSA/SHA1 | 套件串必须带 `:@SECLEVEL=0` |
| TLS1.1 握手被客户端拒 | 新版 curl/requests 默认 minimum_version=TLSv1.2 | 用裸 `ssl` 显式设 min=max=TLSv1_1，别用 curl 默认 |
| 结论随出口变化 / 偶发成功 | 本机 TUN、全局代理、fake-IP 代答 | `socket.bind((物理网卡IP,0))` 或裸 socket 直连，先做负控 |
| 探测到的是 CDN 的 TLS 配置 | 目标前面有 CDN | 先 DoH 解出源站 IP，用 `--resolve`/直连 IP + Host/SNI 钉源站 |
| 模板允许但线上拒绝 TLS1.0 | 服务端 OpenSSL 编译期禁用或 nginx 另有覆盖 | 以线上握手为准，模板只作来源证据 |

## 5. 影响与边界
- TLS1.0/1.1 已被主流浏览器与 PCI-DSS 禁用（合规面），且 `ALL:@SECLEVEL=0` 打开了弱套件的协商面。
- 静态 RSA 套件无前向保密：私钥一旦泄露，已捕获的历史流量可被解密。
- 该结论**单独不足以构成入侵**（本例未取得服务器权限）；与「同机证书私钥泄露」叠加后才有现实意义，报告时应成对引用。