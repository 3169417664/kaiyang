# zke App 6.7.6：备份确认页 onInit 与导入页 quickInputWord 直打 debugPrint/print → release logcat 明文助记词/私钥

**漏洞面**：客户端日志明文打印（info-expose）
**产品**：zke 交易所官方 Android 客户端 `com.fmine.zkeApp` 6.7.6（build 6030039，Flutter AOT / Dart，targetSdk 36）
**定级**：high —— 直接泄露 HD 钱包根凭据（12 词助记词 / 私钥），利用门槛只是「设备开过 USB 调试」或任一能读 logcat 的本地服务。
**证据类型**：纯静态反汇编（blutter，2026-11-18 本机）；动态取证步骤见 §5，尚未上机。

---

## 0. 一句话原理

两个**新页面**各自把明文凭据直接交给 `debugPrint` / `print`，既不经过 App 自带的 `ExLogSanitizer`，也没有 `kDebugMode` 裁剪，release 包里照常写进 logcat（tag=flutter）：

- **备份助记词确认页**：一打开就把整组助记词词表打出来；
- **助记词/私钥导入页的快速输入键盘**：每点一个词块，就把输入框当前**完整文本**打出来。

这两处与已知的 `ExLocalDataHandle.writeValue` 回读打印（kb#30621）是**不同的调用点、不同的触发动作**，不能互相替代。

---

## 1. 前置条件

- 官方 APK：`zke_6.7.6_6030039.apk`（`com.fmine.zkeApp` 6.7.6）
- 静态工具：**blutter**（对 `lib/arm64-v8a/libapp.so` 出 `asm/*.dart` 与 `pp.txt`），`pip install androguard` 可选（只看 APK 元信息时用）
- 动态取证（可选）：装有该 App 的 Android 设备，**用户开过 USB 调试**（adb shell 在 read_logs 组内），或 root，或具备 `READ_LOGS` 的 MDM/厂商日志采集组件
- 不需要：`debuggable=true`、`run-as`、root 读私有目录、自签 CA / MITM、任何服务端接口

---

## 2. Sink A —— 备份助记词确认页 onInit

产物：`asm/yuunresolvedly/datatype/ide/toplevel/hwStickOverloadTableView.dart`
类：`Web3WalletBackUpMnemonicConfirmController`，方法：`onInit`

调用序列（语义还原）：

```dart
r2 = "mnemonic";                       // 常量池键名
final args = Get.arguments();          // Map
field_57 = args["mnemonic"];           // 字段声明 _mMnemonic，整组词表（List<String> / String）
debugPrint(["mMnemonic: ", field_57]); // AllocateArray → _interpolate → bl debugPrintThrottled
```

判据：

1. `onInit` 内出现常量 `"mnemonic"`，紧跟 `Get.arguments` → `Map::[]`，结果写入实例字段；
2. 该字段随后作为 `AllocateArray` 的第 2 个元素与常量 `"mMnemonic: "` 拼块，紧接着 `bl … debugPrintThrottled`；
3. 无 `sanitize` / `ExLogWriter` 调用夹在中间，无 `kDebugMode` 判断。

⇒ 用户进入「备份助记词 → 确认」页面（仅为确认核对，尚未展示任何敏感操作结果）时，助记词全量即落 logcat。

---

## 3. Sink B —— 导入页快速输入键盘 quickInputWord

产物：`asm/yuunresolvedly/precedencelist/conditionalvariable/errorchecking/hwInflateComputationViewController.dart`
方法：`hwEncodeMailingListPage.quickInputWord`（同文件含 `importWalletWithMnemonic` / `importWalletWithPrivateKey` / `goToScan`）

调用序列（语义还原）：

```dart
final text = controller.text;              // [fp,-8] = field_5b(TextEditingController).field_27.text
print(["Original text: ", text]);          // AllocateArray → _interpolate → bl [dart:core]::print
// …替换/拼接逻辑…
print(["Text after replacement: ", text2]); // 同 path → bl [dart:core]::print
```

判据：

1. `quickInputWord` 内从 `TextEditingController.text` 取到当前输入框**完整文本**；
2. 该值作为 `"Original text: "`（以及 `"Text after replacement: "`）的插值参数，直接 `bl [dart:core] ::print`；
3. 两条 print 均无 `kDebugMode` / `assert` / release 裁剪分支。

⇒ 导入助记词时每点一个词块就打印一次当前已输入全文；导入**私钥**时同样的输入框逻辑会把 64hex 私钥文本打出来。

> 注意：这是逐次累积打印，即使只点到第 3 个词，日志里已是「前 3 词」；继续点完即得完整词序，且顺序天然正确（无需猜测词序）。

---

## 4. 为什么内置脱敏没兜住

```bash
grep -n 'sanitize' blutter_out/asm/lib_common/log/ex_log_writer.dart
```

`ExLogSanitizer::sanitize` 只出现在 `ExLogWriter.write`（文件日志）链路；上述两处直接调 `debugPrint` / `dart:core::print`，**根本不经过脱敏器**。这与 kb#30621 的失效原因相同（调用路径绕过 + camelCase 键名不在正则白名单），但 sink 位置独立。

---

## 5. 动态取证（有设备时）

```bash
adb devices
adb logcat -c
adb logcat -s flutter | grep -E 'mMnemonic|Original text|Text after replacement'
```

用**自控钱包**执行：

1. 新建/导入钱包 → 进入「备份助记词」→ 打开「确认」页 ⇒ Sink A 触发；
2. 新建钱包 → 选「导入助记词」→ 在快速输入键盘上逐词点选 ⇒ Sink B 每次点击触发；
3. 选「导入私钥」重复步骤 2 ⇒ 验证私钥文本同样入日志。

期望回显：

```
I/flutter: mMnemonic: [<word1>, <word2>, … <word12>]
I/flutter: Original text: <word1> <word2> …
I/flutter: Text after replacement: <word1> <word2> …
```

判据：词数正确、词序与页面一致、能拼回可用助记词（可用离线派生地址比对确认）即成立。取到后立即销毁，不进报告正文。

---

## 6. 失败 / 常见误判

| 现象 | 原因 / 处理 |
|---|---|
| `-s flutter` 无输出 | 没触发对应页面动作：Sink A 必须真正进入「确认」页（仅点开备份说明页不触发）；Sink B 必须点键盘词块，手打不经过 `quickInputWord` |
| 只看到 `Original text: ` 为空 | 输入框尚未有内容或尚未聚焦；先点词块再看 |
| 认为 release 不打印 | Flutter 的 `debugPrint`/`print` 在 release 仍输出到 logcat；只有被 `kDebugMode` 包裹的代码才被裁掉，本例调用点无判断 |
| 认为 `main()` 里把 debugPrint 置空了 | 需显式 `debugPrint = (…) {}`；全量 grep asm 未见该覆写 |
| 只 grep 字符串就下结论 | 必须看调用序列：常量 `"mMnemonic: "` / `"Original text: "` 与取值来源一起进 `debugPrintThrottled` / `::print` 才算 |
| 把这条和 kb#30621 当成同一条 | 触发动作与代码位置不同：kb#30621 在创建/导入/更新钱包的**存储写入**路径；本条在**备份确认页打开**与**导入页点词**动作上。实测时两条会各自独立出日志，修一处不代表另一处消失 |

---

## 7. 与其他条目的关系

- **kb#30621**（`zke-app-exlocaldatahandle-writevalue-logcat-mnemonic-private`）：同一 App 的 `ExLocalDataHandle.writeValue` 回读 debugPrint，触发于钱包写盘；本条是另外两个独立 sink，**并存不替代**。
- **kb#30625**：私钥导出页把私钥写入系统剪贴板 + 无 FLAG_SECURE，属另一条本地通道（剪贴板/截屏）。
- 组合：Device 一旦可读 logcat，凭据可从三条通道任意获取；修复需逐个页面清除敏感 `print/debugPrint`，而非只改存储封装。

## 8. 修复建议

- 备份确认页不得把助记词内容进任何日志（连 debugPrint 都不行），最多打印「已加载 N 个词」；
- 导入页快速输入的 `Original text` / `Text after replacement` 属调试残留，整段删除；如确需日志，只打印布尔与长度；
- CI 增加规则：禁止 `debugPrint`/`print` 的实参表达式引用 mnemonic/privateKey/controller.text 等敏感字段；
- 统一走 `ExLogWriter` + `ExLogSanitizer`，并补齐 camelCase 键名与词块列表形态。