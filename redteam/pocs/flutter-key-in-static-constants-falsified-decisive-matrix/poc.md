# 负面情报：Flutter+pointycastle 业务的 AES 会话密钥不在 APK 静态常量（决定性试解矩阵证否）

## 场景
博彩站群 Flutter App（pointycastle AES/GCM + ECC 曲线常量在包内），网络响应带 X-Response-Encrypted:true 的 base64 密文，试图从 APK 静态提取 AES 密钥。

## 已证否路线（不要再走）
1. strings 全量挖 key-like（16/24/32 可打印、hex32/64、b64）——且 strings 会产生拼接假象
2. Dart AOT 精确字符串提取后全部候选 raw/md5/sha256/sha1/b64 派生 × ECB/CBC/CFB/OFB/CTR/GCM(n8/n12/n16,tag头尾,AAD)/ChaCha20-Poly1305/固定 nonce × 大样本——8.5 万+ 试解全阴
3. HMAC/SHA 截断 tag 匹配（不依赖加密模式）——全阴
4. SM4 路线：FK 常量不在包内（tree-shake）排除
5. SM2/RSA 路线：密文尺寸 <96B 排除
6. Java 层：Flutter 壳应用 Java 无业务加密（ExoPlayer/OkHttp 的 AES 字符串是库噪音）

## 判据与正面结论
- ping/check 类握手响应 44B = 12B nonce + 16B ct + 16B tag 与 AES-GCM 完美吻合（明文恰 16B=key/token）
- 静态无密钥 + SM2/ECC 曲线常量在包内 + 'ChaCha20-Poly1305'、'/PBKDF2'、'/HKDF' 字符串在 → 协议高度疑似 ECDH/握手派生会话密钥 + AES-GCM，密钥会话级动态

## 闭环路线（需运行时）
- 真机/模拟器 + Frida hook pointycastle KeyParameter/Initialise（用 'invalid parameters passed to AEADBlockCipher' 错误串 xref 定位 AES-GCM 调用点）捕获 key/nonce
- MMKV 落盘取证：token/域名配置在 MMKV（'_key_net_token' 等 key、'data_plus_domains_cache.json'）
- 抓包侧即使拿到密文，无会话密钥不可解；静态侧已穷尽