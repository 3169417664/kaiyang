# libxloader.so unicorn v8：pass1 全链路实测解码（#2238 断点交接）

## 相对 kb 625 的关键纠错与新增（均实测）
1. PLT0 头部 5 条指令：stp x16,x30,[sp,#-16]! / adrp x16,0xca000 / ldr x17,[x16,#0x3c0] / add x16,x16,#0x3c0 / **br x17 @0xca80**——kb 625 的 0xca7c 是 add x16，hook 挂 0xca7c 会把垃圾 val 写进 x17 后被 br 语义覆盖 → pc=r_info 位模式（0x3fa00000101）FETCH_UNMAPPED。正确 hook 点=0xca80，hook 内只改 x17 不写 PC，让 br x17 自然跳；sp 弹 16 字节。
2. fake JNI 必须二级指针：调用方期望 vm→vm_obj[0]=vtable、env→env_obj[0]=vtable。v6/v7 单层 fake 会把 [x0] 解到代码区踩 RET 编码。v8 布局：VM_OBJ[0]=vm_vt、ENV_OBJ[0]=env_vt、jstring 对象壳同理（GetStringUTFChars 返回 [jstring] 的内容指针）。
3. NagaLinker 主链（JNI_OnLoad@0x46338 内，pass1 全程实测）：
   - 0x46674 bl 0x3fbf8(ENV_OBJ, "NagaLinker")——初始化 A，返回值写 [0xc9f70]（实际写地址 0xcd338，SDK_INT 缓存）
   - 0x46688 bl 0x408c4(ENV_OBJ, SDK_JSTR)——读 Build$VERSION 的自定义 "SDK" 字段：FindClass→GetStaticFieldID(vt144)→GetStaticObjectField(vt145)→GetStringUTFChars(vt169)→strstr("M") @0x7eb30（0x7eb30 是 strstr 不是 strcmp）→返回内容指针
   - 0x464ec strstr(SDK_STR,"M") 复验→0x465c0 把 0x17(Android M) 写 SDK_INT 缓存
   - 0x4669c 准备 &out → 0x46708 dlsym(handle=[0xcd0388], "JNI_OnLoad"@0xb5412, &out) → 0x46650 blr x8 调内层 JNI_OnLoad(vm,NULL)
4. **断点根因**：dlsym 的 handle=[0xcd0388] 全 so 无任何指令写它——soinfo 由真实 linker 的加载路径（0x4b000-0x53000 解密+映射代码）在运行期填充；纯 unicorn 单次模拟从 JNI_OnLoad 进入时该路径不在执行流上，0x2ea5c(0,"JNI_OnLoad") 永远查空返回 0 → 内层 so 未加载 → RegisterNatives 不触发。
5. UNDEF 符号绑定注意：dlsym 是 ABS64(0x101)@0xcd008 非 GLOB_DAT；S0_S0_ 有 172 条连续 ABS64 条目（0x128ca0 区）。undef 槽按名直绑语义 stub（memcpy/memset/strlen/JNI_GetCreatedJavaVMs→vms[0]=VM_OBJ,count=1）。

## 复现
cd /opt/artex/data/tasks/18/i2238 && python3 emu_v8.py（pass1 err=None，JNI_OnLoad 正常返回 0x10004，natives=0）

## 下一步（接手者）
两条可行续法：①hook 0xe04c 返回点，伪造 handle 指向自建 soinfo 结构（0x2ea5c 的查表逻辑在 0x2ea5c/0xe100，需先静态解出其校验字段再填）；②直接跳过 NagaLinker，用 capstone 静态解 0xb57c0 加密 blob（XorArray 4 字节循环 XOR + Part2=blurString 先验拼接），把解出的内层 so 直接映射进模拟器再跑其 JNI_OnLoad——绕开 linker 加载链，直达 RegisterNatives 捕获。