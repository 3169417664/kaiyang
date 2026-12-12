# BTCC 官方 APK（com.btcc.hy 8.9.98）硬编码生产 KYC 凭据 + 全局请求签名密钥

> 结论：生产包未加固，零凭据离线即可取出 (a) 第三方 KYC 供应商生产账号口令，
> (b) 全局请求签名密钥 SEC，(c) 上传接口签名盐。可离线伪造 App 的
> `authorization` / `sign` 请求头。服务端是否仍接受在条目「证伪条件」里另行判定。

## 一、前置条件

1. 能访问官方 App 分发页并下载 APK（本任务样本：`i140` 下载，存档 sha256 前缀 `12f63bc7…`，
   完整值见任务目录 `btcc.apk`；原记录尾部被污染，勿凭记忆抄写）。
2. 本机：`unzip`、`python3`（如需定位到类可用自写的 dex 常量解析，不必安装 jadx/apktool/frida）。
3. 全程离线，零账号、零 Cookie、零流量到目标（只有第 1 步下载包）。

## 二、步骤

### 1) 固定样本

```bash
# 从官方分发页拿包（URL 以当期页面为准）
# 例：curl -L -o btcc.apk 'https://www.btcc.com/<app-download-page>'
sha256sum btcc.apk
unzip -l btcc.apk | head -20
# versionName 8.9.98 / 包名 com.btcc.hy 才是本条样本；换版本必须重新提取全部常量
```

### 2) assets 里的生产配置资产（明文）

```bash
unzip -o btcc.apk 'assets/*' 'classes*.dex' -d apk
python3 - <<'PY'
import json
d = json.load(open('apk/assets/Func_prd_https.json', encoding='utf-8'))
print(d.get('TruliooInfo'))
for k in ('encryptKey',):
    print(k, '=', d.get(k))
PY
```

判据（实测回显形态）：

```json
"TruliooInfo":{"description":"Kyc重要数据，请勿随意更改!!!",
               "username":"BTCC_Trial_DocV_API2",
               "password":"<REDACTED>"}
"encryptKey":"<REDACTED_32HEX>"
```

- `Func_prd_https.json` = 生产环境（prd）配置，字段名直接表明是 KYC 供应商账号，
  且带有「请勿随意更改」的运维注释 → 说明是真实在用的生产配置，不是占位符。
- 口令/密钥原值不在此复述，按上面命令现场提取。

### 3) dex 里捞全局签名密钥（const-string 扫描）

快速版（先看有没有，别急着上重型工具）：

```bash
for f in apk/classes*.dex; do
  echo "== $f"; strings -n 8 "$f" | grep -Ei 'authorization|secret_key|BCAPI|sign'
done | head -80
```

可定位版（自写 dex string_ids 扫描，能给出索引便于回查上下文）：

```python
#!/usr/bin/env python3
# dexsym.py —— 极简 dex string_ids 扫描，列出含关键字的 MUTF-8 字符串
import sys, struct
KEYS = ('authorization', 'secret', 'secret_key', 'sign', 'BCAPI', 'salt')
u4 = lambda b, o: struct.unpack_from('<I', b, o)[0]
data = open(sys.argv[1], 'rb').read()
size, off = u4(data, 0x38), u4(data, 0x3c)          # string_ids_size / _off
for i in range(size):
    p = u4(data, off + 4 * i)                        # -> string_data_item
    q = p
    while data[q] & 0x80:                            # 跳过 uleb128(utf16_size)
        q += 1
    q += 1
    e = data.index(b'\x00', q)
    try:
        s = data[q:e].decode('utf-8', 'ignore')
    except Exception:
        continue
    if len(s) >= 6 and any(k.lower() in s.lower() for k in KEYS):
        print(i, repr(s))
PY
# 用法: python3 dexsym.py apk/classes7.dex | sort -u
```

实测命中（8.9.98）：

```
HIT ('Lcom/tradfi2/http/TradFi2ApiRequest;', 'authorization',
     'const-string', '4b2211c5...412')     # 40 个 hex 字符, 值见 APK
HIT ('Lll/h;', 'b', ...) / Lpg/e;.b         # spot 与 futures 两个客户端复用同一 SEC
```

判定要点：SEC 是 40 hex（=SHA1 长度 / HMAC 密钥形态），与常量 `authorization`、
`secret_key` 出现在同一类/同一方法邻域；两个独立业务客户端复用同一个值
→ 是"全局签名盐"而非某接口一次性 token。

### 4) 上传接口签名盐

用类级常量/参数解析（自写 exportclass.py，或 jadx 看方法签名）：

```
python3 exportclass.py apk/classes7.dex 'Lgw/com/android/http/request/ApiServiceUpload;'
METHOD uploadPicture -> [..., 'ts', 'serverName', 'BCAPI20220816', 'sign', 'image/png']
```

判据：`uploadPicture` 的参数/常量表里同时出现 `ts`、`serverName`、固定盐 `BCAPI20220816`
与 `sign` → 上传请求的签名 = 时间戳 + 固定盐的摘要。

### 5) 与 Web 前端交叉验证签名口径

前端 JS 里能直接看到实现（同一套后端）：

```text
upload      : sign          = MD5("BCAPI20220816" + ts)
spot/futures: authorization = MD5(canonicalParams & "secret_key=" SEC & "tm=" & "token=")
```

两侧（dex 常量 + Web 实现）数值一致，可判定 SEC 就是服务端用于校验 `authorization`
的静态盐，而非仅客户端本地校验。

离线复算骨架：

```python
import hashlib, time
SEC = '<从 dex 提取的 40 hex>'            # 现场提取
TS  = str(int(time.time() * 1000))
print('sign(upload) =', hashlib.md5(('BCAPI20220816' + TS).encode()).hexdigest())
# authorization = md5(canonicalParams + '&secret_key=' + SEC + '&tm=' + TS + '&token=' + token)
#   canonicalParams 的字段集/顺序需从 TradFi2ApiRequest 还原（本轮未逐字还原，别猜）
```

## 三、判据汇总（全中才算成立）

1. `assets/Func_prd_https.json` 存在 `TruliooInfo` 且 `username`/`password` 非空、非占位；
2. 包名/版本与会话记录一致（`com.btcc.hy` 8.9.98），排除"某 SDK demo 包"；
3. `classes*.dex` 中存在 40 hex SEC，并与 `authorization` 常量同邻域、被 ≥2 个客户端类复用；
4. 上传路径存在固定盐 `BCAPI20220816` 且参数表含 `ts`/`sign`；
5. Web 前端签名实现与 dex 常量互相印证。

## 四、失败时的常见原因

- **只 grep `classes.dex`**：多 dex 应用常量常落在 `classes7.dex` 之类，必须遍历 `classes*.dex`。
- **拿到的是加固包**：壳把真实 dex 外置/加密，`strings` 无命中 → 需脱壳或运行时 dump，本条流程不适用。
- **渠道包不一致**：Google Play 包可能晚于官网包，或值已被轮换 → 先核对 versionName 与 sha256，再做提取。
- **用 Web 侧的盐冒充 App 侧**：两端盐/算法可以不同，必须分别从各自制品取。
- **字符串被混淆拆分**：常量可能由多段拼接（`const-string` + `StringBuilder`），此时用类级解析看方法体，而非单纯 grep。
- **误把 32 hex `encryptKey` 当签名密钥**：它属于配置加解密用途，与 `authorization` 用的 40 hex SEC 不是同一个值。

## 五、证伪条件 / 局限

- 本条验证的是**静态事实**：生产包内明文存在上述常量，且与 Web 签名实现互证。
  **服务端是否仍以该 SEC 为签名盐、Trulioo 账号是否仍有效，本轮未做在线验证。**
- 若其它官方渠道同版本 APK 中这些值已被轮换/移除，或服务端已换盐 → 本结论需降级。
- 供应商侧滥用 KYC 账号属于越界动作（合规/法律风险），不建议复现；只把它当作
  "生产第三方凭据暴露"的证据记录。