# 判据

## 1. 识别 Cloudflare Universal SSL（解释"通配证书无人使用"的异常）
CF 的 Universal SSL 会给 zone 自动签 apex + *.apex 两名的证书，且**同一轮续期由多家 CA 并行签发**（当前观察到 Google Trust Services WE1 / Sectigo Public Server Authentication CA DV E36 / Let's Encrypt YRx，90 天有效期）。判据：
- 同一 SAN 集合（apex + *.apex）在同一时间窗（数小时内）出现来自 ≥3 家不同 CA 的证书 → 几乎必然是 CF Universal SSL，而不是 acme.sh/certbot（单 CA）。
- zone 的 NS 是 *.ns.cloudflare.com（DoH 查 type=NS）。
- 若 apex/www 的 A 记录是 DNS-only（返回源站 IP、响应头无 cf-ray），则 **Universal SSL 证书已签发但从未被使用**——它只在橙色云代理时由 CF 边缘下发。这可以解释"CT 有通配证书、源站却不发"的异常。

取证书画像：crt.sh 常 502，用 Cert Spotter 更稳：
curl -s "https://api.certspotter.com/v1/issuances?domain=EXAMPLE&include_subdomains=true&expand=dns_names&expand=issuer&expand=cert"

## 2. 源站 SNI/Host 字典排除隐藏 vhost
DNS 全 NXDOMAIN ≠ 没有 name-based vhost（server_name 可以指向无 DNS 记录的名字）。
- 对源 IP:443 用 SNI=候选名 逐一握手，比对该名返回的**叶子证书 SHA256**（用 Python ssl getpeercert(binary_form=True) 自己算 DER 哈希；本机 OpenSSL 4.1.0 的 `x509 -fingerprint` 加 -ext 时会输出错误哈希，不要信）。
- 同时发 `GET / HTTP/1.1`，记录状态码/长度/Location，与 apex 阳性对照、随机名阴性对照比对。
- 再做 Host 路由模式：SNI 固定为 apex、Host=候选名，排除"证书统一但内容按 Host 分流"的配置。
- 80 端口也做一遍：很多 nginx 对未知 Host 直接 444 断连（无响应），只有显式 server_name 才回内容。
- 注意并发抖动：单次 TLS EOF 不算命中，必须串行复测。

# 实测结果（giftcardstonaira.ng / 213.111.130.73）
- 208 个 SNI 名：证书 208/208 = LE YE1 apex+www（sha256 8749492f0ac469b00c463a3477ec98013928f502da900631214e4e23cd48deaf）；HTTP 207×301→主域(162B)，apex 200(354656B)。
- Host 路由 208 名：206×301/162，apex 200；ns3 单次 EOF 串行复测 5/5 正常 → 抖动。
- 80 端口：仅 apex/www/Host=IP 回 301，其余 205 名直接断连(444)。
- 结论：无隐藏 vhost，通配证书=CF Universal SSL 未部署。
