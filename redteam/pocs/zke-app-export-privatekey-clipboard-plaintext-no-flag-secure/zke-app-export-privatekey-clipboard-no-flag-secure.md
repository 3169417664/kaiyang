# zke App 6.7.6：私钥导出页把私钥明文放进系统剪贴板 + 全 App 无 FLAG_SECURE

**漏洞面**：客户端密钥暴露（info-expose / 剪贴板 + 屏幕捕获）
**产品**：zke 交易所官方 Android 客户端 `com.fmine.zkeApp` 6.7.6（build 6030039，Flutter AOT）
**入口**：App 页面路由 `/web3_export_private_page`（`Web3ExportPrivatePage`）→ 点击复制按钮 → `Web3ExportPrivateController.copyToClipboard`
**定级**：high —— 直接暴露 HD 钱包私钥（拿到即等同钱包资金被完全控制）；未定 critical 是因为需要用户主动点「复制」，且需设备上存在能读剪贴板的应用（输入法/剪贴板管理器/前台应用）。
**证据类型**：纯静态反汇编（Dart AOT）；动态取证步骤见 §5，本轮未上机。

---

## 0. 一句话原理

导出页的「复制」动作把 `getWalletEntity().privateKey` **原样**写进系统剪贴板：

```dart
// 还原后的语义（来自 asm 调用序列）
void copyToClipboard() {
  Clipboard.setData(ClipboardData(text: field_53.value));   // field_53 = privateKey
  // 仅 toast "copy success"，无清空、无 setSensitive
}
```

同时 App 全库没有 `FLAG_SECURE`、也没有任何屏幕保护插件，所以私钥页与助记词备份页还能被截图/录屏/最近任务缩略图捕获。两条通道都绕过了 App 自己的加密存储。

---

## 1. 前置条件

- 官方 APK：`zke_6.7.6_6030039.apk`（`com.fmine.zkeApp` 6.7.6）
- 静态工具：**blutter**（对 `lib/arm64-v8a/libapp.so` 出 `asm/*.dart` 与 `pp.txt`）
- 设备侧（动态验证才需要）：设备上已创建/导入过一个 HD 钱包；知道该钱包的 **6 位本地钱包口令**（App 自己保存，可经 `getWalletPassword` 本地读取，且校验无次数限制、无锁定、无生物识别）
- 不需要：服务端账号、root、debuggable、重打包

---

## 2. 步骤一：定位剪贴板写入点（决定性判据）

```bash
grep -rn "ClipboardData\|Clipboard::setData" blutter_out/asm --include=*.dart | head
```

反汇编原文（`asm/yuunresolvedly/defer/specializedarray/taskswitch/hwAskDataMemberSlider.dart`，`Web3ExportPrivateController::copyToClipboard`）：

```
// 取 controller.field_53（RxString）
Instance_ClipboardData  (text: <field_53.value>)
bl  Clipboard::setData
```

紧随其后只有提示字符串（字符串池 `"copy success"`），**没有**：
- `Clipboard.setData(ClipboardData(text: ""))` 之类的清空；
- 定时清空剪贴板的逻辑；
- `setSensitive` / `EXTRA_IS_SENSITIVE` 标记；
- 二次确认或生物识别。

判据（照抄即可）：
1. `Instance_ClipboardData` 的 `text` 参数取自 controller 的某个字段（本例 `field_53`），而不是地址字段；
2. `Clipboard::setData` 之后同一函数内无清空/无敏感标记调用；
3. 页面侧提示只是 `copy success` 之类的 UI toast。

---

## 3. 步骤二：证明复制的是私钥而不是地址

看同一 controller 的 `loadNet` 赋值链（`hwShootDeclaringPageView.dart`）：

```
walletId = GetNavigation 参数
bl  getWalletEntity(walletId)
LoadField: r1 = r0->field_13        ; Web3WalletV2Entity.field_13 = privateKey
StoreField: controller.field_53     ; ← copyToClipboard 复制的就是它
```

字段偏移依据 `Web3WalletV2Entity` 的 ToJson 适配器键序（`hwUnmarshalAsynchronousNavigationBar.dart`）：

```
walletId(field_7) / walletName(field_b) / mnemonic(field_f) / privateKey(field_13)
/ password(field_17) / address(field_1b) / isBackUp(field_2b) / coinList(field_33)
```

⇒ `field_13` 是 `privateKey`，不是 `address(field_1b)`。这一步是把「复制地址」误判为「复制私钥」的唯一有效排除手段。

---

## 4. 步骤三：屏幕保护与敏感剪贴板标记的阴性检索

必须三项全 0，否则本条不成立或要拆分结论：

```bash
# ① 屏幕保护（Android 原生标记 + 常见 Flutter 插件名）
grep -rniE "FLAG_SECURE|setFlags|screen_protector|flutter_windowmanager|preventScreenshot|secure_application" blutter_out/asm | wc -l   # 期望 0
strings -n 6 apk/lib/arm64-v8a/libapp.so | grep -iE "FLAG_SECURE|screen_protector|secure_application" | wc -l                              # 期望 0

# ② 敏感剪贴板标记（Android 13 EXTRA_IS_SENSITIVE）
grep -rniE "IS_SENSITIVE|setSensitive" blutter_out/asm | wc -l   # 期望 0
```

本例实测：全 asm 与 `libapp.so` strings 对上述关键词 **全部 0 命中**；`sensitive` 唯一命中是业务路径 `/fe-vcard-api/card/sensitive/detail`，与本条无关。依赖清单与代码中也没有屏幕保护插件 ⇒ 私钥页/助记词备份页可被截图、录屏、最近任务快照捕获。

补充对照（避免夸大）：助记词备份页 `Web3WalletBackUpMnemonicPage`（`hwBeatConditionalManager.dart`）只渲染文字，无 Clipboard/QR/Share；其余 10 余处 `Clipboard.setData` 复制的是地址（`hwDropHookPage.dart` copyAdress 等）；QR 仅编码收款地址（`Web3ReceiveCoinPage`，`QrImageView data=controller.field_23=address`）；全 asm 无 `getExternalStorageDirectory`/`/sdcard/`/`Environment.` 使用；唯一写入端点 `/web3/v1/user/sync_address` 的 body 仅 `{chainId,address,walletId}`，不含助记词/私钥。

---

## 5. 步骤四：动态复现（有设备时；本轮未执行）

用**自控钱包**（新建一个测试钱包），不要用真实用户资产。

1. **进入导出页**：钱包管理页 → 导出私钥 → 在 `PassWordBottomDialog` 输入 6 位钱包口令。
   - 期望：口令正确时回调 `Get.toNamed('/web3_export_private_page', {walletId})` 放行；错误时仅置错误标志并清空输入，无计数/锁定。
2. **点复制**：点击导出页上的复制图标（绑定 `Web3ExportPrivateController.copyToClipboard`）。
   - 期望：界面提示 `copy success`。
3. **读剪贴板自证**：同一设备上另起一个具备剪贴板读取能力的应用（输入法 / 剪贴板管理器 / 前台 App）；Android 13+ 可直接下拉剪贴板浮层查看。
   - 期望：读到与导出页显示一致的 **64 hex 私钥**。
   - Android 10+ 后台应用读剪贴板受系统限制，所以验证要用前台应用/输入法/剪贴板管理器，或直接用系统剪贴板浮层。
4. **截屏自证**：在导出页 / 12 词助记词备份页执行系统截图、录屏，或按 Home 后查看最近任务缩略图。
   - 期望：页面内容被完整捕获（无黑屏/无遮罩）。

判据：第 3 步读到 64hex 私钥即「私钥经剪贴板离开 App 沙箱」成立；第 4 步缩略图可见即「可截屏」成立。

---

## 6. 失败 / 常见误判

| 现象 | 原因 / 处理 |
|---|---|
| 剪贴板里是 0x 地址而非私钥 | 看错了 controller：地址复制点另有（`copyAdress` 等 10 余处 `Clipboard.setData` 复制的都是地址）。必须按 §3 追到 `field_13` |
| 复制后剪贴板很快变空 | App 或第三方剪贴板管理器做了自动清空；此时降级为「短暂暴露」，需测清空延迟 |
| 剪贴板浮层显示「已保护/敏感」 | 有 App 设置了 `EXTRA_IS_SENSITIVE`；用 §4 复核，命中则不成立 |
| 截图是黑屏 | 存在 `FLAG_SECURE`；用 §4 复核，可能只保留剪贴板这一半结论 |
| 后台应用读不到剪贴板 | Android 10+ 的既有约束，不是漏洞不成立；改前台应用/输入法/系统剪贴板浮层 |
| 只有 Android 13+ 才显示浮层 | Android 10–12 需要前台应用或输入法读取，等价成立 |
| 把「存储加密」当成不报的理由 | 存储侧是加密的；泄漏点是剪贴板与屏幕，属另一条通道 |

证伪条件（任一成立则本条不成立）：`copyToClipboard` 复制的不是 `field_13` 而是地址；复制后立即清空剪贴板或设置了敏感标记；私钥页存在 `FLAG_SECURE` 等屏幕保护。本例反汇编已逐项排除。

---

## 7. 与本靶标其他条目的关系

- `zke-app-exlocaldatahandle-writevalue-logcat-mnemonic-private`（KB#30621，finding#348）：**同一 App 的另一条明文通道** —— 助记词/私钥/钱包口令经 `debugPrint` 进 logcat。本条是**用户可见操作路径**（导出页复制 + 截屏），不需要 USB 调试/root，前置是「用户复制过私钥」。
- 两者可组合：logcat 与剪贴板覆盖不同设备接触方式，报告里并列，不互相替代。
- 钱包口令本身可本地读取且校验无锁定（另条），使「进入导出页」这一前置门几乎不构成阻力。

---

## 8. 修复建议（给报告用）

- 导出私钥页禁止「一键复制」，或复制时对内容做分片/限时显示，不提供整串复制；
- 若必须复制，Android 13+ 必须设置 `ClipDescription.EXTRA_IS_SENSITIVE`，并在固定短延时（或页面 onPause/onDestroy）后清空剪贴板；
- 私钥页、助记词页、钱包口令页设置 `FLAG_SECURE`（Flutter 侧接入 `screen_protector`/`flutter_windowmanager`），阻断截图、录屏、最近任务缩略图；
- 导出口令门加入次数限制/锁定与生物识别二次认证，口令不得可被本地无条件读取。