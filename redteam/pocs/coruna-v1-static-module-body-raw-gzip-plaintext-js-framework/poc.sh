# /v1/static 模块体 = 裸 gzip 明文 JS（可离线枚举 + 全量源码审计）

## 0. 与「模块命名可离线推导」条目的关系（先看，避免误判重复）
- 既有条目 `coruna-v1-static-seed-module-name-sha256-offline-derivable` 解决的是「**怎么算出文件名**」，并把模块体判为「高熵、非 UTF-8、无 JS 关键字 = 加密/打包」，结论停在结构层暴露（medium），明确写「未取得模块解密 key」。
- 本条解决的是「**拿到之后是什么**」：13/13 派生名返回的是**裸 gzip**（首两字节 `1f8b`，且响应头**没有** `Content-Encoding: gzip`），本地 gunzip 后是**可读明文 JS**；模块内容不是 control channel 业务代码，而是完整的 iOS/JavaScriptCore 缺陷验证框架。影响从「目录可枚举」升级为「整条植入链运行时源码可审计」。
- 两者可串用：枚举方法见上条，本条专注模块体形态判定与源码取证。

## 1. 前置条件
- 零账号 / 零 Cookie / 零 Authorization / 零 Referer；**不需要**浏览器、iOS 设备或环境指纹。
- 本机 `curl` 8.x，必须 `-sk --noproxy '*'` 直连（走平台代理常见 TLS EOF 或响应被改写 = 最大假阴性来源），串行 ≥2s。
- `python3` 或 `node`（算 sha256、gunzip、去混淆）。

## 2. 取载荷页并导出 seed
```bash
H='https://<投放域>'
P='<entry_point 完整路径，如 /v1/static/<32hex><名字>.html>'
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'

curl -sS -k --noproxy '*' -A "$UA" -o page.html \
  -w '[%{http_code}] %{size_download}B %{content_type}\n' "$H$P"
# 期望：200 / 约 51KB / text/html

grep -oE '[0-9a-f]{16}' page.html | sort -u
# 期望唯一命中一个 16hex seed（实样 9eb2b99484c8f631）
```
> 载荷页文件名中段字符在转述/复制时易丢，**一律从线上现取**（或从零鉴权的 `/api/chain-targets` 取 `entry_point`），不要凭记忆拼。

从页面里 atob 出 stage1 加载器，确认算法原文（本构建为 `I=IM(e.p+M).substring(0,40)` + `GET e.$+I+".js"`；**后缀随构建可能是 `.js` 或 `.min.js`，以 stage1 原文为准**）。

## 3. 离线派生全部模块名
```python
import hashlib
seed = "9eb2b99484c8f631"
ids = ["<从 page/stage1 还原出的 40hex 模块 id>", ...]
for m in ids:
    print(m, hashlib.sha256((seed + m).encode()).hexdigest()[:40])
```
先把 stage1 内置哈希函数 `IM()` 与标准 SHA-256 做一次同串比对（MATCH 才继续），否则公式不成立、派生命会全 404。

## 4. 批量取回并判定形态（关键步骤）
```bash
I='<40hex 派生名>'
curl -sS -k --noproxy '*' -A "$UA" -o mod.bin \
  -w '[%{http_code}] %{size_download}B ct=%{content_type}\n' "$H/v1/static/$I.js"

xxd -p -l2 mod.bin          # 期望 1f8b（裸 gzip）
file mod.bin                # 期望 gzip compressed data
gunzip -c mod.bin > mod.js  # 若报错，先确认不是服务端已解压的明文

head -c 200 mod.js; grep -c 'function' mod.js
# 期望：可读 JS、有大量 function/变量名，而非高熵乱码
```
批量脚本对 13 个派生名逐个执行（串行 2s、各 1 次），记录 `[http_code, size, 首两字节]`。

## 5. 判据（三条同时成立才算命中）
1. 13/13（或全部派生名）HTTP 200，响应体首两字节 `1f8b`，且响应头**无** `Content-Encoding`（说明是裸 gzip，curl 不会自动解压）；
2. `gunzip` 成功，解压后为可读 JS（有函数/变量/字符串），体积从数千到十几万字节；
3. 同命名空间 32hex/随机名对照全 404（本例 62 个 → 60×404(384B)+2×502(150B)+0×200），排除「任意名都 200」的兜底页。

实样体积：`9fd93b94…=160887B`、`0&lt;…&gt;97489…=136309B`、`b099ff22…=37022B`、`29&lt;…&gt;b05c…=36307B`、`9075&lt;…&gt;57…=36024B`、`70049138…=29264B`、`65177404…=28408B`、`3c04ae31…=24426B`、`1c5bd923…=24305B`、`291b914c…=19624B`、`98f0c8fb…=18135B`、`40a27e79…=14704B`、`0f2be2a4…=8380B`。

## 6. 内联模块：XOR 解码补全清单
模块体里存在形如 `([..].map(x=>String.fromCharCode(x^K)).join(""))` 的内联编码表（本样本 708 处，K 随段不同）。把每处的数组按同一 K 还原成字面量后，可再解出 3 个未单独落盘的模块（实样 8309B / 12440B / 9026B），合计 16 个模块体、约 700KB 源码。脚本思路：正则抓数组 + 同段 K → 逐元素异或 → 回填源码 → 再按 `function`/`var` 边界切模块。

## 7. 源码性质取证（决定危害定级）
在解压后的明文里 grep：
```bash
grep -nE 'JSEvaluateScript|jitCagePtr|WasmJitCageCallPrimitive' plain/*.js
grep -nE '__TEXT|__DATA|__DATA_DIRTY|__AUTH_CONST|__LINKEDIT' plain/*.js
grep -nE '_dlfcn_globallookup|CFRunLoopObserverCreateWithHandler|_OBJC_CLASS_\$_NSUUID' plain/*.js
grep -nE 'JavaScriptCore\.framework|SpringBoard\.framework|libxml2\.2\.dylib|CoreML\.framework' plain/*.js
```
实样命中：JSC JIT cage 操作（`jitCagePtr`、`_ZN3JSC10LinkBuffer8linkCodeERNS_14MacroAssemblerENS_20JITCompilationEffortE`、`_ZN3JS&lt;ns&gt;0SecureARM64EHashPins27allocatePinForCurrentThreadEv`）、`WasmJitCageCallPrimitive only supports 8 register args`、Mach-O 段名、dylib 符号与路径清单（JavaScriptCore/CoreML/MediaToolbox/SpringBoard/HomeSharing/ActionKit/RESync/libxml2.2.dylib）、反调试环境指纹。⇒ 这不是业务脚本，是完整的 iOS/JavaScriptCore 缺陷验证框架源码。

## 8. 常见失败原因
| 现象 | 原因 / 处理 |
|---|---|
| 派生名全 404 | ① 走了代理被改写；② 载荷页文件名抄错（中段丢字符）；③ `IM()` 不是标准 SHA-256（带 salt/字节序变换），必须先做 MATCH 自证；④ 后缀用错（`.js` vs `.min.js`，以 stage1 原文为准） |
| 200 但 `file` 显示 HTML/384B | 打到了 nginx 404 兜底页；检查路径拼接与 40hex 长度 |
| `gunzip` 报 `not in gzip format` | 响应已被中间层解压或改写；改 `--noproxy '*'` 直连，并用 `xxd -p -l2` 确认原始字节 |
| 只取到 1~2 个模块就收工 | 必须从 page/stage1 还原**全部** 40hex 模块 id 批量派生，再叠加内联 XOR 解码补全 |
| 只看长度不看形态 | 200 且长度合理也可能是兜底页；必须同时看 `1f8b`、gunzip 后可读性、32hex 对照 404 |

## 9. 影响边界与定性
- **已实证**：公开载荷页零鉴权；13/13 派生命匿名直取；模块体为裸 gzip 明文 JS；约 700KB 源码完整落盘可审计；内容为 iOS/JavaScriptCore 缺陷验证框架。
- **未实证**：未在真机执行、未取得指令控制面、未取得模块下发 key（如果存在）。故按「源码/组件仓库公开」定 high，不宣称拿下植入链控制权。
- 修复方向：载荷页不得内联 seed；模块体做设备绑定 + 短时票据的真实鉴权，不要以「文件名不可猜」当访问控制；禁止对未命中路径返回可区分的体积/耗时特征。