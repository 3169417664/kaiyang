# 808Pay APK 加固壳硬编码 AES-128-CTR 密钥 → 离线还原原始 DEX

## 1. 现象与判定

- APK 里 `classes.dex` 只有 **15,452 字节**、`classes(n).dex` 不存在 → 典型"壳"（真实代码不在 DEX 里）。
- `assets/tmp_p3gcx74m.dat` ≈ **9,952,063 字节**，且 ZIP 中央目录里 `compress_size > file_size`（已加密/不可压缩）→ 就是加密后的代码载荷。
- 壳 `classes.dex` 单类 `Lo/c/B;`，方法名自解释：
  `loadAndDecrypt / readIntBE / injectDexIntoHost / makeInMemoryDexElements`。

```bash
unzip -o 808pay.apk 'classes.dex' 'assets/*'
ls -l classes.dex assets/tmp_p3gcx74m.dat
unzip -v 808pay.apk | grep -E 'classes|tmp_'
```

## 2. 静态定位密钥（androguard 读 <clinit>）

壳在 `<clinit>` 用 `fill-array-data` 把常量写进静态字段，`loadAndDecrypt` 里是：

```java
Cipher.getInstance("AES/CTR/NoPadding")
      .init(2 /* DECRYPT_MODE */, new SecretKeySpec(K, "AES"), new IvParameterSpec(IV))
      .doFinal(enc);
```

观察到的硬编码值（该样本）：

```
K  = 988e5fb50d2288ade0a2e8c85b180285   (AES-128)
IV = 0fe8365dbd4ea23232c93fabd1f48fd0   (CTR initial counter, 128-bit)
```

定位脚本要点（不依赖固定正则，换个壳也能套）：

```python
from androguard.misc import AnalyzeDex
d, dx, _ = AnalyzeDex("classes.dex")
for m in dx.find_methods(classname="Lo/c/B;", methodname="<clinit>"):
    for ins in m.get_method().get_instructions():
        print(ins.get_name(), ins.get_output())   # 找 fill-array-data / const-string
```

若用 jadx：直接搜 `AES/`（Cipher 模式串）与 `fill-array-data` 的数组字段，再回看谁调用了该字段。

## 3. 离线解密 + 拆容器

```python
import hashlib, struct
from Crypto.Cipher import AES
from Crypto.Util import Counter

K  = bytes.fromhex("988e5fb50d2288ade0a2e8c85b180285")
IV = bytes.fromhex("0fe8365dbd4ea23232c93fabd1f48fd0")

ctr = Counter.new(128, initial_value=int.from_bytes(IV, "big"))
pt  = AES.new(K, AES.MODE_CTR, counter=ctr).decrypt(open("assets/tmp_p3gcx74m.dat","rb").read())

print("pt[:8] =", pt[:8])      # 期望 b'dex\n037\x00'
print("sha256 =", hashlib.sha256(pt).hexdigest())

# 容器格式：[BE int count] 然后循环 { [BE int len][dex bytes] }
off, count = 0, struct.unpack(">i", pt[0:4])[0]
off = 4
for i in range(count):
    ln = struct.unpack(">i", pt[off:off+4])[0]; off += 4
    dex = pt[off:off+ln]; off += ln
    print(i, ln, dex[:8], hashlib.sha256(dex).hexdigest())
    open(f"unpacked_{i}.dex","wb").write(dex)
```

本次结果（可作阳性对照）：

```
pt[:8] = b'dex\n037\x00'
count = 2
dex0 len=9,662,852  sha256=211dd21c45a55c95...   magic dex\n037
dex1 len=  289,136  sha256=ca9ad6dbd10bd76f...   magic dex\n037
```

> 注意：AES-CTR 无填充，解密长度必须与密文严格相等；**能解出 `dex\n037` 才算成立**，前面出现少量乱码通常是没跳过 8 字节容器头。

## 4. 影响边界（该样本的结论，别拔高）

```bash
for f in unpacked_*.dex; do strings -a "$f" > "$f.txt"; done
grep -iE 'https?://' *.txt        | sort -u
grep -aiE 'AKIA|LTAI|AKID|PRIVATE KEY|BEGIN RSA|0x[0-9a-f]{40}' *.txt | head
```

- 仅命中第三方 SDK 主机：`cloudauth.yunverify/aliyuncs`（Alipay Zoloz 实名）、`bugly`、`sensorsdata`、`huawei`(HMS)、`mpaas`。
- 自有类只有 `com.jt8.cn.MainActivity`（转发 `myjt8://` 深链）。
- **无** mms/upms/withdraw/agent/wallet 业务路径、无云 AK/SK、无 PEM 私钥、无真实 TRON/0x 地址。

→ 结论：**客户端代码/载荷披露成立，加固形同虚设**；但解出的内容不含可直接利用的服务端凭据，因此严重度按 low 记，不能直接换算成"管理员后台/服务器/数据库权限"。若同类样本解出的 DEX 里出现业务 API 域名 + 签名密钥 + 管理端路径，则应立即把影响升级到越权/后台接管方向继续打。

## 5. 通用化清单（换其他加固壳时按序尝试）

1. 比 `string_ids_size / class_defs_size` 与文件体积，判断是否壳（壳通常 class_defs ≤ 几十）。
2. `unzip -v` 找 `compress_size > file_size` 的 assets 条目 —— 加密载荷的强特征。
3. 在壳 DEX 里搜 `AES/`、`Cipher`、`<clinit>` + `fill-array-data`、`System.load`、`InMemoryDexClassLoader`。
4. 优先假设 CTR（无填充、长度严格相等）；解不出再退回 CBC/ECB/GCM 与"密钥=MD5(某常量)[8:24]"这类派生。
5. 判定成功 = 明文以 `dex\n0xx\x00` 开头。
6. 解出后先做影响定性（第三方 SDK vs 业务代码 + 凭据），再决定是否值得继续。