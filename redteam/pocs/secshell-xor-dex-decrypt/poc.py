# 通付盾 SecShell 次 dex 离线解密

适用：APK 内 `assets/A3AEECD8.dex`（或同名 hex 命名资产）为加密 dex、`lib/arm64-v8a/libA3AEECD8.so` 存在时。

步骤：
1. `pyelftools` dump 壳库 `.dynsym`，定位 `_Z8XorArrayPvjj`（ARM64，本例偏移 0xea70）；
2. `capstone` 反汇编该函数：函数在栈上构造 4 字节密钥 `0xAB,0x12,0x34,0xCD`（strb w4,[sp,#0x10..0x13]），随后循环 `eor`；
3. Python 解密（密钥按输出偏移 i&3 取）：
```python
d=open('A3AEECD8.dex','rb').read()
k=b'\xab\x12\x34\xcd'
open('plain.dex','wb').write(bytes(b^k[i&3] for i,b in enumerate(d)))
```
4. 校验头 `dex\n035\x00` 与 header file_size 字段==实际长度，再 androguard 解析。

坑：
- 同密钥对 `assets/meta-inf/enc.mf`、`assets/maindata/*.txt`、`wb_PE.dat` 一律无效——XorArray 只用于次 dex，其它资产是另一套加密，别浪费时间横向试；
- 壳库符号表里只有这一个解密原语（GetAbsoluteEncryptJar/__LoadDexLow/High 都围着它转）；
- 注意通付盾把真实业务 dex 明文内嵌在 classes.dex 偏移 81920 起的拼接区（可能多块 dex 连续排布，扫全部 `dex\n035` 头，别只解第一块）。