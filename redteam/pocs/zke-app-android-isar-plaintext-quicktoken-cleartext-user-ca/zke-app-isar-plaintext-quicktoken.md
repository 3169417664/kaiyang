# zke App 6.7.6：永久会话凭据 quicktoken 明文落盘（未加密 Isar）+ 明文流量/信任 user CA

**漏洞面**：客户端本地存储 + 网络安全配置（info-expose）
**产品**：zke 交易所官方 Android 客户端 `com.fmine.zkeApp` 6.7.6（build 6030039，targetSdk 36，Flutter AOT）
**定级**：medium —— 危害是「永久账户接管凭据泄露」，但需要设备侧前置（root / 取证镜像 / 用户装一次自签 CA 或 MDM 下发 CA）

## 0. 为什么这条值得复刻

服务端那一半已经单独成立并有动态实测：
- `zke-app-quicktoken-no-revoke-quick-login-ato`（kb#30614）
- `zke-app-quicktoken-免密凭据-不受登出-改密吊销-持久化账户接管`（kb#30615）

即：一枚 32hex quicktoken = 可无限次调 `POST /unified/app-auth/user/quick_login` 铸造全新会话，**登出和改密都不吊销**。
本条补齐链条的另一半：**这枚 quicktoken 在客户端就是明文躺着的**。两条合起来 = 「拿到设备上的一个文件 = 账户永久接管，且用户改密无法止损」。

## 1. 前置条件

- 已取得官方 APK（`zke_6.7.6_6030039.apk`），能 `unzip`
- 静态分析工具：`pip install androguard`（4.1.4 可用）、blutter（对 Flutter AOT `libapp.so` 反编译，产出 `blutter_out/asm/*.dart` 与 `blutter_out/pp.txt`）
- 实际提取凭据需要设备前置，二选一：
  - root 设备 / 物理取证镜像（可读 `/data/user/0/com.fmine.zkeApp/`）
  - 诱导用户安装自签 CA（或 MDM 下发 CA）后做 HTTPS MITM
- **不可用的路**（已确认）：App 未 `debuggable`，`adb run-as` 不可行；`allowBackup=false`，`adb backup` 不可行

## 2. 步骤一：AndroidManifest —— 备份关闭，但明文流量与自定义 NSC 全开

```bash
unzip -o zke_6.7.6_6030039.apk -d apk

python3 -c "from androguard.core.axml import AXMLPrinter; \
print(AXMLPrinter(open('apk/AndroidManifest.xml','rb').read()).get_xml().decode())"
```

关键片段（原文）：

```xml
<application android:allowBackup="false"
             android:usesCleartextTraffic="true"
             android:networkSecurityConfig="@7F160003" ...>
```

`application` 上**没有** `debuggable` / `fullBackupContent` / `dataExtractionRules`。

判据：
- `allowBackup="false"` ⇒ 排除 `adb backup` 这条路（别浪费轮次）
- `usesCleartextTraffic="true"` ⇒ 全局允许 HTTP 明文
- 存在自定义 `networkSecurityConfig` ⇒ 必须继续解该资源，别停在 Manifest

## 3. 步骤二：network_security_config —— 所有 host 放行明文 + 信任 user CA

资源 `0x7F160003` 落在 `res/uM.xml`（文件名随混淆变化，按 id 反查，不要硬编码）：

```bash
python3 -c "from androguard.core.axml import AXMLPrinter; \
print(AXMLPrinter(open('apk/res/uM.xml','rb').read()).get_xml().decode())"
```

原文：

```xml
<base-config cleartextTrafficPermitted="true">
  <trust-anchors>
    <certificates src="system"/>
    <certificates src="user"/>
  </trust-anchors>
</base-config>
```

判据：`src="user"` 出现 ⇒ 用户安装的 CA 被当可信锚点 ⇒ **MITM 不需要 root、不需要重打包**，只要用户点一次「安装证书」。这是把「本地读取」之外又开了一条低门槛入口。

## 4. 步骤三：quicktoken 明文写入链（blutter asm 检索）

```bash
grep -rn '"quick_token"' blutter_out/asm
grep -n 'putObjectAsync\|putObject' blutter_out/asm/lib_common/utils/ex_common_storage_utils.dart
grep -rn 'Isar::open\|encryptionKey' blutter_out/asm/lib_common/storage/isar_ce/ex_isar_storage.dart \
                                       blutter_out/asm/isar_community/isar.dart
```

调用链（原文证据）：

```
<login 页 asm>::_finishLoginWith(quickToken, userInfo)
  → r1 = "quick_token"
  → bl ExCommonStorageUtils::putObjectAsync
lib_common/utils/ex_common_storage_utils.dart::putObject
  → ExIsarStorage.putObject(key, value)
lib_common/storage/isar_ce/ex_isar_storage.dart::putObject
  → jsonEncode(value) → Isar collection ExIsarStorageEntry(key, value)
  （Isar 不可用时回落 GetStorage 明文 JSON —— 两条路都不加密）
```

判据：字符串常量 `quick_token` 与 `putObject/putObjectAsync` 在**同一条调用链**上，且没有前置的加密/Keystore 包装调用。

## 5. 步骤四：Isar 库未加密（决定性判据）

```bash
grep -rn 'Isar::open' blutter_out/asm/lib_common/storage/isar_ce/ex_isar_storage.dart
grep -n  'open'     blutter_out/asm/isar_community/isar.dart
```

结果：
- 调用点只有 `Isar.open([ExIsarStorageEntry, AccountProfile], getApplicationDocumentsDirectory().path)`
- `isar_community/isar.dart::open` 只有 2 个位置参数，**没有 `encryptionKey` 形参**

⇒ 库文件 `/data/user/0/com.fmine.zkeApp/app_flutter/default.isar` 是明文 Isar。取证时 `strings default.isar` 即可直接看到 32hex quicktoken。

## 6. 步骤五：同一未加密库里 AccountProfile 也存凭据

```bash
grep -n 'CollectionSchema<AccountProfile>' -A40 blutter_out/pp.txt
```

`Map<String, PropertySchema>(32){ ..., "quickToken":..., "userJson":..., "userToken":... }`

旁证（证明运行时确实写入并用于免密恢复）：
- `account_profile.dart::toString()` 拼接 `", userToken: "`、`", quickToken: "`、`", userJson: "`
- `hwInputInviteArray.dart::switchAccount → ...storedAccount(..., quickToken: profile.quickToken)`

⇒ 即便只清掉 `quick_token` 这个 KV，`AccountProfile.quickToken` 还是明文。

## 7. 对照：唯一被加固的那份副本（说明为何仍需报）

```bash
grep -n 'AndroidOptions' -A8 blutter_out/pp.txt
grep -rn 'login_v2_session' blutter_out/asm
```

`_snapshot` 组 `{origin,uid,quickToken,version:2,token|refreshToken,deviceId,publicKey,deviceCredentialId}` → `FlutterSecureStorage.write(key:"login_v2_session", ...)`，实例 `AndroidOptions{ encryptedSharedPreferences: true, KeyCipherAlgorithm, StorageCipherAlgorithm }`（pp `AndroidOptions@24dee41`）。

即：开发者**知道**要保护 quicktoken，但只保护了 `login_v2_session` 这一份；`quick_token` KV 与 `AccountProfile` 两份明文副本让 Keystore 加固归零。**这也是本条报告的论证重点 —— 不是「没做安全」，而是「做了一半」。**

## 8. 判据清单（照抄即可定案）

| # | 判据 | 命中表现 |
|---|------|---------|
| 1 | Manifest 明文放行 | `usesCleartextTraffic="true"` 或 NSC `cleartextTrafficPermitted="true"` |
| 2 | 信任 user CA | NSC `trust-anchors` 内 `<certificates src="user"/>` |
| 3 | 凭据明文写入 | `quick_token` 字符串与 Isar/SharedPreferences 写入同链，无加密调用 |
| 4 | 存储介质未加密 | Isar `open()` 无 `encryptionKey`；或 SharedPreferences 非 Encrypted 版 |
| 5 | 同一库/同域另一集合也有凭据字段 | `AccountProfile.quickToken/userToken` |
| 6 | 该凭据在服务端不吊销 | 见 kb#30614：登出后、改密后 quick_login 仍 code 0 |

1–5 为静态可判；6 决定危害上限（永久接管 vs 一次性会话）。

## 9. 取到 quicktoken 之后

直接接 kb#30614 / kb#30615 的利用链：

```
POST /unified/app-auth/user/quick_login
Headers: exchange-client: app, code-source: flutter（+ time/sign）
Body:    {"quicktoken":"<32hex>", "uid":"<uid>", ...}
→ code 0 + data.token → /fe-co-api/get_user_info 验证身份
```

注意：**这是越权使用，只在授权范围内、且只对自控账号做。**

## 10. 失败/常见误判

- **只看 Manifest 就下结论**：`usesCleartextTraffic` 常被 NSC 覆盖，必须解 NSC 资源（本例资源名是混淆后的 `uM.xml`）。
- **以为 allowBackup=false 就取不到**：它只挡 `adb backup`；root/取证镜像/MITM 三条路仍在。同理 `debuggable=false` 只挡 `run-as`。
- **看到 `EncryptedSharedPreferences` 就判「已加密，不报」**：必须全量搜同一凭据的其他副本（KV 键名、POJO 字段名、toString、snapshot 组装点）。本例明文副本有两处。
- **凭 Isar 目录名猜加密**：`default.isar` 名称无意义，唯一判据是 `open()` 无 `encryptionKey` 形参。
- **拿 `strings libapp.so` 找 `quick_token` 却以为没有存储**：Flutter AOT 字符串在 libapp.so 数据段，必须配 blutter 的 asm/pp 看调用链，否则只有常量没有语义。
- 不要把 MITM 得到的真实用户 quicktoken 写进报告正文；示例一律用 `<32hex_quicktoken>`。

## 11. 边界

纯静态结论，全程未安装、未运行、未向目标发任何请求。复现到「真的从设备抠出 quicktoken」这一步属于设备取证，需明确授权；验证时只用自控账号，取到即销毁。