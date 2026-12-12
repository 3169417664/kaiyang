# libxloader.so 静态解密链终局定性（i2352 实测，修正 kb 611/629/630 的「内层 so 单一 blob」模型）

## 核心结论（一句话）
libxloader.so 是通付盾 SecShell 的**通用 in-memory 链接器（NagaLinker）+ ART 运行时 hooker**，不是「解密单一内层业务 so」的简单壳。内层业务代码（NativeNet 鉴权头/nativePostPromise/getEncryptKey）分布在【运行时解密的三保护模块 libhdog/libresh/libvenh】+【经 ART OpenMemory/OpenDexFilesFromOat hook 解密的 classes.dex】中，**不存在于 libxloader.so 明文里**，静态直接 export 不可行。

## 字符串证据（全文件 3772 条 strings 提取，关键项）
- 保护模块加载：libhdog.so / libresh.so / libvenh.so（0xb5327/0xb5332/0xb533d）
- 读加密 dex：classes.dex / classes%d.dex（0xb603f/0xb604b）
- ART hook 目标（dlsym 解析的 mangled 符号）：_ZN3art7DexFile10OpenMemoryEPKhj...（0x220493 起 ~20 条，含 OpenMemory/OpenCommon/OpenDexFilesFromOat/ClassLinker::OpenDexFilesFromOat/OatFileManager::OpenDexFilesFromOat/ClassVerifier::VerifyClass/MethodVerifier）
- MONO 支持（通用壳证据）：mono_image_open_from_data_with_name / libmono.so / hwSetInterpreter（0xb56e0/0xb5704/0xb570f）
- 反调试：LD_PRELOAD(0xb52ac) / "signature verify fail!"(0x21fc87) / "The device is already rooted"(0x21fd2c) / /proc/self/maps(0xb53c0) / /proc/self/fd/%s(0xb62ff) / /proc/%d/task/%s/stat(0xb620f) / kill -9 %d(0xb623d)
- NagaLinker 自标识(0xb5730)、"malloc AopHeader %s"(0xb5743)、"Bad AOP magic"(0xb5757)、dl_iterate_phdr(0xb5720)

## APK 实测（unzip -l）
lib/arm64-v8a 无 libhdog/libresh/libvenh——三模块运行时生成/解密，印证「运行时解密模块」模型。libxloader.so 是唯一自研壳。

## 业务方法名零明文命中（关键阴性）
全文件 grep NativeNet/getEncryptKey/nativePostPromise/postPromise/Authentication/NativeCommon/aesEncrypt 全 0 命中；仅 encrypt(0x21f632)、AES(0x2235d0) 两处（j2c 加密代码内字符串）。方法名在运行时解密模块内，静态不可定位 nativePostPromise。

## 控制流（capstone 反汇编）
0x47374/0x488cc/0x47b3c/0x4af40 一簇为【AopHeader 自构 + CRC32 内联校验 + 平坦化状态机派发】，非解密主循环。状态机：w8 承载 state，cmp w8,0x6b25fdb/0x6b25fdc/0xd847911/0xace5b46/... 逐态派发，mov/movk 常数盲化（0x48900-0x48928 连串 movk 为 j2c 常数盲化特征）。

## AopHeader 结构（钉死）
0xb57a8 = { u64 0xed/0xf8 + u32 0xa3 + u32 0x0 + CRC32 标准查表(table[0]=0x00000000, table[1]=0x77073096, table[2]=0xEE0E612C, table[3]=0x990951BA) }——这是 CRC 校验容器头（配合 0x4af40 内联 crc32 + inflate import 做解压校验），不是密文 blob。kb 629「0xb57c0 起 MB 高熵 blob」已彻底证伪为 CRC 查表。

## RW 段 0x138000-0x238000 定性
中等熵(5-6.5)区域实为【NagaLinker 自身代码 + C++ mangled 符号表】(_Z17WDynamicLibSymbolPvPKc/_Z19WInlineHookFunctionPvS_PS_/_Z20WDynamicLibOpenAliasPKcS0_ 等)，是链接器/hook/反调试代码，非业务代码、非密文。

## 对后续 worker 的结论性建议（换维度）
① 静态 export 内层 so 此路不通（业务方法名+代码全在运行时解密模块，需先攻克 libhdog/libresh/libvenh 的生成逻辑，该逻辑本身在平坦化 j2c 状态机内，代价极高）；② 唯一可行路径仍是【Frida 真机/模拟器 hook NativeNet 动态抓真实鉴权头】（#2345 并行线），或【直接抓真实客户端流量】——设备级鉴权头名/格式/取值算法只在运行时内存可见；③ AES 密钥+sign 协议已全知（kb 566/658），缺的只有「Authentication param」这一个字段，投入产出比上动态抓取远优于继续静态死磕。