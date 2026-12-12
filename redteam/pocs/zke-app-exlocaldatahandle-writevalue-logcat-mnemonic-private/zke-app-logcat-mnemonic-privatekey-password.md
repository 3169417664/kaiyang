# zke App 6.7.6：ExLocalDataHandle.writeValue 回读值明文 debugPrint → logcat 泄露 HD 钱包助记词/私钥/钱包口令

**漏洞面**：客户端日志（info-expose / 明文日志打印）
**产品**：zke 交易所官方 Android 客户端 `com.fmine.zkeApp` 6.7.6（build 6030039，Flutter AOT，targetSdk 36）
**定级**：high —— 直接泄露 HD 钱包根凭据（助记词/私钥）与钱包口令，且利用门槛只是「设备开过 USB 调试」或任一能读日志的本地服务；不需要 root、不需要 debuggable、不需要重打包。
**证据类型**：纯静态反汇编（Dart AOT）。动态取证步骤在 §5，尚未上机执行。

---

## 0. 一句话原理

开发者写了一个「安全存储」封装，键值写进 `flutter_secure_storage` 之后**立刻读回来并 debugPrint**：

```dart
// 还原后的语义（来自 asm 调用序列）
class ExLocalDataHandle {
  static final _s = FlutterSecureStorage();

  Future<void> writeValue(String key, dynamic value) async {
    try {
      await _s.write(key: key, value: value);
    } catch (e) {
      debugPrint(e);                       // catch 分支（0x17dd5a4 _interpolateSingle）
    }
    final v = await _s.read(key: key);     // 0x17dd5c4
    debugPrint('=== $v ===');              // 0x17dd600 "=== " + v + 0x17dd614 " === " → 0x17dd634
  }
}
```

于是**加密存储本身没破，明文从日志里走掉了**。钱包助记词/私钥 JSON 和钱包口令都经过这个函数。

---

## 1. 前置条件

- 官方 APK：`zke_6.7.6_6030039.apk`（`com.fmine.zkeApp` 6.7.6）
- 静态工具：`pip install androguard`（4.1.4 可用）+ **blutter**（对 `lib/arm64-v8a/libapp.so` 出 `asm/*.dart` 与 `pp.txt`）
- 动态取证（可选）：一台装有该 App 的 Android 设备，**用户开过 USB 调试**（adb 属于 shell 组，在 read_logs 组内，因此 release 包也能 `adb logcat`），或 root / 具备 `READ_LOGS` 的 MDM/厂商日志采集组件
- 不需要：`debuggable=true`、`run-as`、`adb backup`、root 读私有目录、自签 CA、MITM

---

## 2. 步骤一：定位泄漏函数（决定性判据）

```bash
grep -rln "ExLocalDataHandle" blutter_out/asm --include=*.dart
# → yuunresolvedly/shadowing/hwDisplayImmediateUpdatingWebview.dart
#   yuunresolvedly/precedencelist/functionobject/annotation/hwShootDeclaringPageView.dart
```

反汇编原文（`hwDisplayImmediateUpdatingWebview.dart`，`ExLocalDataHandle.writeValue` @ `0x17dd524`）：

```
0x17dd55c: r1 = Instance_FlutterSecureStorage   ; Obj!FlutterSecureStorage@24deea1
0x17dd564: bl  FlutterSecureStorage::write
0x17dd570: bl  AwaitStub
0x17dd5b8: ldur x2, [fp, #-0x78]                ; key
0x17dd5c4: bl  FlutterSecureStorage::read
0x17dd5d0: bl  AwaitStub
0x17dd600: r16 = "=== "                        ; [pp+0x37130]
0x17dd614: r16 = " === "                       ; [pp+0x37138]
0x17dd624: bl  _StringBase::_interpolate
0x17dd634: bl  print.dart ::debugPrintThrottled
```

判据（照抄即可）：
1. `FlutterSecureStorage::write` → `Await` → `FlutterSecureStorage::read` → `Await` → `debugPrintThrottled` 出现在**同一个函数**里；
2. 传给 debugPrint 的字符串数组含块状定界常量（本例 `"=== "` / `" === "`），且中间元素就是 read 的返回值（`[fp,-0x70]`）；
3. 无 `ExLogSanitizer.sanitize` / `ExLogWriter` 调用夹在中间。

补充观察：同一类里的 `readValue`（0x1790518）与 `deleteValue`（0x17dc018）都**只有**单次 storage 调用、无 debugPrint —— 打印只发生在**写入路径**上，这一点决定了复现动作（见 §5）。

---

## 3. 步骤二：确认钱包敏感值确实走这个函数

在 `hwShootDeclaringPageView.dart`（钱包仓库/页面逻辑）里三处调用点：

### ① 创建钱包落盘 `createWalletDataToLocal`

```
0x2028458: r16 = "mnemonic"
0x2028474: r16 = "privateKey"
0x2028490: bl  Map::Map._fromLiteral          ; {"mnemonic": …, "privateKey": …}
0x20284c8: bl  JsonCodec::encode              ; → JSON 字符串
0x20284dc: bl  ExLocalDataHandle::writeValue  ; key = walletId
```

### ② 更新钱包 `updateWallet`（读-改-写）

```
0x17dd364: bl ExLocalDataHandle::readValue
… 改写 mnemonic / privateKey …
0x17dd3ec: bl ExLocalDataHandle::writeValue
```

⇒ **每次编辑钱包（改名、切链、重新派生等触发 updateWallet）都会把整份助记词+私钥再打一遍。**

### ③ 钱包口令 `saveWalletPassword`

```
0x185a500: GDT[...] ("-")                     ; 入参 join("-")
0x185a540: r2 = "password"                    ; [pp+0x33c90]
0x185a548: bl ExLocalDataHandle::writeValue   ; key="password", value=口令
```

⇒ 钱包 password（很多场景下就是转账二次确认的口令）同链路明文打印。

---

## 4. 步骤三：为什么内置脱敏没兜住（二次判据）

`lib_common/log/ex_log_sanitizer.dart` 确实做了脱敏，两条正则：

```
_mnemonicRegex   = \b([a-z]{3,8}\s){11,23}[a-z]{3,8}\b
_privateKeyRegex = ("(?:token|access_token|refresh_token|secret|password|private_key|mnemonic|seed)":\s*")([^"]+)(")
```

但两处失效：

1. **调用路径绕过**：`writeValue` 直接 `bl debugPrintThrottled`，不经过 `ExLogWriter`/`ExLogSanitizer::sanitize`；
2. **正则本身不匹配**：钱包 JSON 的键是 camelCase 的 `"privateKey"`，而私钥正则白名单里只有 snake_case 的 `private_key`；助记词正则要求 12–24 个空格分隔小写词，包在 `{"mnemonic":"…"}` 里时首尾有标点，也可能漏过。

所以「有脱敏代码」不能当成「不报」的理由——必须检查敏感写入点是否**真的**走脱敏器。

---

## 5. 步骤四：动态取证（有设备时；本轮未执行）

前置：设备已安装官方 App，用户在开发者选项里打开过 USB 调试（release 包同样可被 shell 组读 logcat）。

```bash
adb devices
adb logcat -c
adb logcat -s flutter | grep -E '=== |"mnemonic"|"privateKey"'
```

在 App 内依次触发（用**自控钱包**，勿用真实用户数据）：
1. 新建钱包 / 导入助记词 → 触发 `createWalletDataToLocal`
2. 设置或修改钱包口令 → 触发 `saveWalletPassword`
3. 编辑该钱包任一属性 → 触发 `updateWallet`

期望回显（示例，值为占位）：

```
I/flutter: === {"mnemonic":"<12 words>","privateKey":"<64 hex>"} ===
I/flutter: === <wallet-password> ===
```

辅助 grep（防止 tag 被重定向）：`adb logcat | grep -iE 'mnemonic|privatekey|=== '`。

判据：能完整还原 JSON（助记词词数正确、私钥长度匹配曲线），即成立。取到后立即销毁，不进报告正文。

---

## 6. 失败 / 常见误判

| 现象 | 原因 / 处理 |
|---|---|
| `adb logcat -s flutter` 什么都没有 | 没触发**写入**路径：`readValue` 不打印。必须新建/导入/改钱包；旧钱包只「解锁查看」不一定会写 |
| 日志里只有 `=== null ===` | 写入失败（storage 异常）后 read 返回 null；看 catch 分支是否打了异常 |
| 认为 release 包不输出 | Flutter 的 `debugPrint` 在 release 仍走 `print` → `I/flutter`；只有 `kDebugMode` 包裹的代码才会被裁掉。本例调用点无 `kDebugMode` 判断 |
| 认为 `debugPrint` 被 `main()` 置空 | 需显式 `debugPrint = (…) {}` 才静音；全量 grep asm 未见该覆写（只有 `Field <::.debugPrint>` 的 late 初始化） |
| 只看 Manifest 就排除 | `debuggable=false` 只挡 `run-as`，不挡 `adb logcat`（shell 组在 read_logs 内） |
| 静态只 grep 字符串 | 必须看调用序列；`"=== "` 常量单独出现说明不了任何事，要看它和 read 返回值一起进 `debugPrintThrottled` |
| 把口径写成「存储未加密」 | 错。这条存储侧是 `flutter_secure_storage`（加密），泄漏点是日志。落盘明文是另一条（见 §7） |

---

## 7. 与本靶标其他条目的关系

- `zke-app-android-isar-plaintext-quicktoken-cleartext-user-ca`（kb#30620）：**同一 App 的另一条明文通道**——会话凭据 `quick_token` / `AccountProfile.quickToken` 明文落在未加密 Isar。本条是**钱包根凭据**经**日志**外泄，机制、前置、影响面均不同，两条并列，不互相替代。
- kb#30614 / kb#30615：拿到 quicktoken 后的账户接管链。若从 logcat 先拿到钱包私钥，则直接走链上盗币，**不依赖**服务端任何接口。
- 组合杀伤：`adb logcat`（本条，拿私钥/助记词）与私有目录 Isar（kb#30620，拿 quicktoken）通常受同一设备前置约束（USB 调试 / root），一次接触设备即可全拿。

## 8. 修复建议（给报告用）

- 删除 `writeValue` 里的 `read` 回读与 `debugPrint`（`debugPrint` 不应承载任何存储值，最多打 key 名与长度）；
- 若确需调试日志，统一走 `ExLogWriter` → `ExLogSanitizer`，并把 `privateKey`/`mnemonic`/`password` 的 camelCase 形态补进白名单；
- 发布构建禁止直接调用 `debugPrint/print` 处理任何密钥材料，可用 CI 静态检查拦截；
- 钱包口令与助记词不应进入任何通用 KV 封装（哪怕底层是加密存储）。