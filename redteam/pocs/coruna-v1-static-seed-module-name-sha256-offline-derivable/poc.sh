# 投放体系 /v1/static 模块命名可离线推导（seed 硬编码于公开载荷页）

## 0. 前置
- 零凭据：载荷页与模块体均匿名可读，无需 Cookie / Authorization / Referer。
- **不需要浏览器**：Node 或 Python 的 hashlib 即可复算 sha256。
- 信道：`curl -sk --noproxy '*'` 直连（走平台代理常见 TLS EOF / 响应被改写 = 最大假阴性来源）；串行 ≥1.5s。
- 目标形态：nginx 前置的静态投放目录 `/v1/static/`，文件名形如 `<32hex><名字>.html`（单页载荷）与 `<40hex>.min.js`（运行时模块）。

## 1. 拿到载荷页真实 URL（不要手抄文件名）
载荷页文件名是「32hex 前缀 + 少量字符 + 名字」，中段字符在转述/复制链路里很容易丢，**一律从线上现取**，不要凭记忆拼：
```bash
H='https://<投放域>'
# 路径 A（首选）：从链调度接口直接取 entry_point（该接口本身零鉴权，见 kb 同类条目）
curl -sS -k --noproxy '*' "$H/api/chain-targets?ios=<版本>" | python3 -c 'import sys,json;d=json.load(sys.stdin);print(json.dumps(d,ensure_ascii=False)[:2000])'
# 期望：返回体里每个 chain 带 entry_point / workers / exfil 主机端口
# 路径 B：已知载荷页 URL 时直接 GET
P='<entry_point 或完整 /v1/static/...html 路径>'
curl -sS -k --noproxy '*' -o page.html -w '[%{http_code}] %{size_download}B %{content_type}\n' "$H$P"
# 期望：200 / 约 51KB / text/html
grep -oE '[0-9a-f]{16}' page.html | sort -u | head     # 定位 16hex seed 字面量
```
实取样例：页面原文含 `globalThis.<ns>.<fn>("9eb2b99484c8f631")` 与 `fKmC3e(<载荷页自身目录>)`。
- `<ns>.<fn>` 是随机命名的命名空间与函数（每次构建不同），**不要按名字硬编码**，按「16hex 字符串实参」定位即可。
- 同一页面里还有 base64 的 stage1（本例 atob 解出 29869B）。

## 2. 从 stage1 里读出加载算法（关键判据，必须逐字对上）
```bash
# page.html 里找长 base64 → atob 得 stage1.bin
python3 - <<'EOF'
import re,base64
html=open('page.html','rb').read().decode('utf-8','ignore')
for b in sorted(re.findall(r'[A-Za-z0-9+/]{500,}={0,2}',html), key=len, reverse=True)[:3]:
    try: d=base64.b64decode(b+'==')
    except Exception: continue
    if b'function' in d or b'=> ' in d or b'substring' in d:
        open('stage1.bin','wb').write(d); print('stage1', len(d)); break
EOF
tr ';' '\n' < stage1.bin | grep -nE 'substring\(0, ?40\)|\.min\.js|sha256|SHA-256' | head
```
实取样例原文：`I=IM(e.p+M).substring(0,40)`，随后 `await <XHR GET e.$+I+'.min.js'>`。
即 **模块名 = sha256(seed + 模块id) 的前 40 个 hex 字符**，请求路径 `/v1/static/<I>.min.js`。

## 3. 离线复算（无浏览器、无环境指纹）
```bash
python3 - <<'EOF'
import hashlib
seed="9eb2b99484c8f631"
ids=["24891df0ab293df386bd8f32d2a0d0f133acd7ba",
     "2d83c4fc8b99596ca82284e59b3ca76d07aadcf0"]
for m in ids:
    print(m, "->", hashlib.sha256((seed+m).encode()).hexdigest()[:40])
EOF
# 实样输出第 1 条：40a27e7916aa554e6d38d39beb6bb7ee095692ed
# 第 2 条前缀 9fd93b94a0a7c7e、后缀 afcd1fa2e3f8dd10f64371f（中段由本公式直接给出，勿手抄，抄写链路会吞字符）
```
**先做算法一致性自证**（这一条是整条结论的支点）：从 stage1 里取内置哈希函数 `IM()`，对已知串求值与标准 SHA-256 双向比对。
实样：`IM(seed+"538aaeb39414c0abcfa0ae2025a5d3896f6ca002")` = `651774047bf8d72258a5f04785c9dabf5e79367030c35929a2e9074e22d413c9`，与 Node `crypto.createHash('sha256')` 同串输出逐字节一致 → 判定 `IM == SHA-256`。
实现方式：用 `node -e` + `vm` 沙箱把 stage1 里那个哈希函数单独切出来跑（剥离浏览器 API 依赖），或用 Python 复写后与运行时页面里同一个 mid 的已知派生名对齐。

## 4. 取回模块体（判据：真存在，不是 200 兜底页）
```bash
curl -sS -k --noproxy '*' -o m.js -w '[%{http_code}] %{size_download}B\n' "$H/v1/static/<40hex>.min.js"
python3 - <<'EOF'
import math,collections
d=open('m.js','rb').read(); c=collections.Counter(d)
print(len(d), round(-sum(v/len(d)*math.log2(v/len(d)) for v in c.values()),4), 'bits/byte')
EOF
```
实样：派生名 `ad970e88980634bcb2eda0c998a27881686dd29e` 的 `.min.js` → **200 / 1316B / entropy 7.8684 / 非 UTF-8 / 无 JS 关键字**。
→ 高熵 + 无明文 = 加密/打包后的模块体，而非 nginx 兜底页。

## 5. 必做的阴性对照（否则会把扫描噪声当命中）
```bash
for n in 00000000000000000000000000000000 1234567890abcdef1234567890abcdef; do
  curl -sS -k --noproxy '*' -o /dev/null -w "$n -> %{http_code} %{size_download}B\n" "$H/v1/static/$n.min.js"
done
```
实样：62 个 32hex 名 → 60×404（384B nginx 404）、2×502（150B）、**0×200**。
⇒ 该命名空间只接受 40hex 派生名；32hex / 数字母面不存在，可排除「任意文件名都 200」的兜底页误判。

## 6. 判据总结（三条同时成立才算命中）
1. 公开载荷页 200 且含 16hex seed 字面量（零鉴权可得）；
2. stage1 加载器原文含 `sha256(seed+id)[:40]` 语义（`IM(e.p+M).substring(0,40)` + `'.min.js'`），且内置哈希与标准 SHA-256 比对 MATCH；
3. 离线派生的 40hex 名 GET 回 200 且为高熵非 UTF-8 体，同时 32hex/随机名对照全 404。

## 7. 失败时的常见原因（按出现频率）
- **走平台代理** → TLS EOF / 200 变 5xx / 体被改写。一律 `--noproxy '*'`。
- 手抄载荷页文件名 → 中段字符被吞，直接 404 并误判「页面已下线」。永远从 `entry_point` 现取。
- 把 `hnJNrf("...")` 里的函数名当参数名硬编码 → 构建变了就失效；只认 16hex 实参。
- 只导出 seed 没验证哈希一致性 → 若 `IM()` 不是标准 SHA-256（例如带 salt 前缀、字节序变换），派生命会全 404，结论不成立。**必须先做 MATCH 自证**。
- 用 32hex / 数字母名探测 → 全 404，误判「命名空间不存在」。
- 只取到一个模块就收工 → 应从页面里 XOR/还原出全部 40hex 模块 id 批量派生，得到整条链的组件清单（实样 13 个 id 批量派生）。
- 把 200 的长度当唯一判据 → 需同时看 entropy 与是否 UTF-8/含 JS 关键字。

## 8. 边界与定性
- 泄露面 = 「投放体系运行时组件仓库目录」：可离线枚举、匿名下载全部模块，绕过按 UA/环境指纹动态下发的保护。
- **未**取得模块解密 key、**未**在真机执行、**未**取得指令控制面；故定级 medium（结构层暴露），不宣称拿下植入链控制权。
- 相邻面：同域 `/openapi.json` 零鉴权公开 250+ 管理路由（管理数据面运行时统一 401），`/api/chain-targets` 按 ios 版本下发链决策；`/api/admin/decrypt` 在 openapi 中声明为自由字典体且 securitySchemes 为空，与运行时统一 401 不一致 —— **键名维度无 oracle**，不要在这上面耗时间。

## 9. 修复方向
- 载荷页不得内联 seed；模块命名改用服务端签发的短时票据（一次性 token + 过期）。
- 模块体做真实鉴权（设备绑定 + 短时凭据），不要只靠「名字不可猜」当访问控制。
- 目录层禁止对未命中路径返回与命中路径可区分的体积/耗时特征（避免命名空间 oracle）。