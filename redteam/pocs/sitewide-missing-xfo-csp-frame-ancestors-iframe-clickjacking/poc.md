# 整站无 XFO / 无 CSP frame-ancestors → 任意第三方 iframe 嵌入（点击劫持）

## 适用面
想快速判定某站是否构成点击劫持面：真实业务页（非 WAF 挑战页）既不返回 `X-Frame-Options`，CSP 里也没有 `frame-ancestors`。

## 步骤 1：头部判型（只读，30 秒）
```bash
U='https://<HOST>/'
UA='Mozilla/5.0 (X11; Linux x86_64; rv:128.0) Gecko/20100101 Firefox/128.0'

curl -sS --noproxy '*' -D - -o /dev/null -A "$UA" "$U"
# 判据：HTTP 200 + content-type: text/html + 响应头中
#       没有 x-frame-options
#       没有 content-security-policy（或 CSP 里没有 frame-ancestors）
```

排除「单条缓存/单路径偶发」：
```bash
curl -sS --noproxy '*' -D - -o /dev/null -A "$UA" "$U?zqx9=$(date +%s)"   # 冷 URL，期望 cf-cache-status: MISS
curl -sS --noproxy '*' -D - -o /dev/null -A "$UA" "https://<HOST>/<登录或订阅或钱包桥路径>"
```
三处都无这两个头 ⇒ 全站级缺失。

## 步骤 2：真实浏览器嵌入验证（唯一可信证据）
```html
<!-- 验证者页面，任意 origin（实验室用 http://127.0.0.1:PORT，不要用 file://） -->
<iframe src="https://<HOST>/" width="1280" height="900"></iframe>
```
Playwright 有头 Chromium（`--no-proxy-server` / `--no-proxy-server` 或 args=[]），读 iframe：
- `frame.url()` 仍是目标站
- frame 内 `document.title` 是真实业务标题
- frame 内 `document.querySelectorAll('*').length` 数量级正常（本例 3064）、正文可读
- 父页无 frame 拦截错误（无 `Refused to display ... in a frame` 报错）

## 必做对照
- 经平台/中间代理时可能拿到 WAF 挑战页：`403` + `cf-mitigated: challenge`，且挑战页本身**带** `x-frame-options: SAMEORIGIN` 与 `default-src 'none'`
  → 说明「缺头」是业务页特性，不是拦截层特性。此时换出口直连再测。
- 若只有某个 `/embed` 类路径可嵌入，不算整站缺陷；必须找到含登录/订阅/钱包 UI 的普通路径也可嵌入。

## 失败时的常见原因
- 用 HEAD 请求：部分边缘只对 GET 下发完整头
- 只看首页就下结论，未排除缓存条目差异（补冷 URL）
- 把 WAF 挑战页当业务页（看 `cf-mitigated`、字节数、页面文案）
- 目标返回 `X-Frame-Options: SAMEORIGIN` 但验证者页面与目标同源子域：仍可能可嵌入，但影响缩小，需单独评估
- 实际利用需要受害者已登录：匿名 iframe 只能证明「可嵌入」，不能证明「能代操作」

## 影响写法
- 定性：整站点击劫持面（UI redress）。验证者用透明覆盖层把 iframe 盖在诱饵按钮上，诱导已登录用户点击钱包签名/订阅/资金操作。
- 不要写成「会话劫持」或「output encoding validation」；无脚本执行。
- 若目标本身提供 embed 产品，报告需明确区分「期望的 embed 路径」与「全站无限制」。