解密命令（任意平台）：
python3 -c "d=open('A3AEECD8.dex','rb').read(); k=b'\xab\x12\x34\xcd'; open('plain.dex','wb').write(bytes(b^k[i&3] for i,b in enumerate(d)))"

静态定位路径：
1. unzip APK 取 lib/arm64-v8a/libA3AEECD8.so 与 assets/A3AEECD8.dex
2. 符号表找 _Z8XorArrayPvjj（XorArray）、_Z13__UpdateDex__i（__UpdateDex__：mmap 后调 XorArray(buf, len, 0) 再回写加载）
3. XorArray 内 mov w4,#-0x55(0xAB)/w4,#0x12/w3,#0x34/w3,#-0x33(0xCD) strb 到 sp+0x10..0x13 构造密钥，循环 buf[i] ^= key[i&3]
4. 解出明文 dex 头 "dex\n035\0"，androguard 直接解析