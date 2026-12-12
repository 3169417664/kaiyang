# Dart AOT snapshot 字符串精确边界提取（替代 strings）

## 问题
`strings` 直接跑 libapp.so 会把 snapshot 里连续排列的字符串常量拼接成一长串，产生假密钥/假 URL（例如真实密钥串被拼成 '5eeefca380d02919dcontrol channelc6558bb6d8a5d'）。

## 编码规律（Dart 3.x compressed-pointers，实测验证）
- snapshot 头：magic 0xdcdcf5f5 (LE) + length(int64) + kind(int64, kFullAOT=3) + version(32B hash) + features(cstring, null 结尾)
- 字符串对象 fill 流：**每串前 1 字节 = 0x80 + 2*len**（Smi 左移 1 位；len≤63 单字节），随后 len 字节 latin-1 数据
- WriteUnsigned varint：continuation 字节 <0x80（贡献 7 位）、终止字节 ≥0x80（贡献低 7 位）——与字符串前缀规律一致
- 多个字符串 cluster（canonical/非 canonical/符号表）交错分布在 isolate snapshot data 区

## 提取脚本核心
```python
data = open('libapp.so','rb').read()
# readelf -S 拿 .rodata 区间（含 _kDartIsolateSnapshotData）
i, out = lo, []
while i < hi:
    b = data[i]
    if b >= 0x80:
        v = b & 0x7f
        if v % 2 == 0 and v > 0:
            ln = v >> 1
            if i+1+ln <= hi and all(0x20 <= c <= 0x7e for c in data[i+1:i+1+ln]):
                out.append(data[i+1:i+1+ln].decode()); i = i+1+ln; continue
    i += 1
```
11.2MB libapp.so 实测提取 27067 个字符串，前缀规律 10+ 样本验证（'wishlist'→0x90、'data_plus_domains_cache.json'→0xb8=0x80+56）。

## 验证口径
- 提取后按精确长度（16/24/32）筛 AES key 候选、hex32/hex64/b64 模式挖掘，比拼接串可靠
- 残留长 hex 串多为 pointycastle ECC 曲线常量（secp/brainpool/SM2 分段 BigInt），注意去伪