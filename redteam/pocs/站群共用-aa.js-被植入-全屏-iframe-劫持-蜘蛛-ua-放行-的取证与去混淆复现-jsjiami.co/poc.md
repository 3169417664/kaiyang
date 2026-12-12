# 站群共用 /aa.js 全屏 iframe 劫持（蜘蛛放行 / cloaking）取证复现

## 适用与前置

- 目标为站群/企业站，首页 HTML 含 `<script src="/aa.js"></script>`（同段多个租户站常引用同一路径、同一份文件）。
- 文件为 `jsjiami.com.v7` 混淆（特征：`_0x` 变量名 + 大字符串数组 + 解码函数 + 尾部 `jsjiami.com.v7` 注释/SDK 片段，常见还内嵌 51.la 统计）。
- 能直连源站；零凭据。本机挂代理时 **必须** `--noproxy '*'`，并 `--resolve` 钉真实 IP。

## 1. 取文件 + 定指纹

```bash
T=www.pc8833.com
IP=154.208.186.16          # 实测源站；换目标时替换

curl -sk --noproxy '*' --resolve $T:443:$IP -D - -o aa.js "https://$T/aa.js"
wc -c aa.js
md5sum aa.js
```

判据（同时满足即高度可疑）：

1. `HTTP/2 200`，`Content-Length: 7311`（本样本尺寸；被重新混淆后尺寸会变，以下条为准）；
2. 正文首行是 `_0x` 混淆代码、含 `jsjiami.com.v7` 特征；
3. `md5sum` = `9fd5ce8221f14ab069a51c2268f374b0`（本样本）。

> 同一 md5 出现在多个租户域 → 判定"站群共用同一份被篡改脚本"，说明共享模板或共享 docroot 已被写入，不需要逐站审计。

## 2. 沙箱桩 DOM 执行：直接抓 iframe 落地地址（推荐）

不解码字符串表也能拿到 IOC：用假 DOM 跑脚本，把 `document.createElement('iframe')` 的 `src`/`style` 记录下来。真实 UA 与蜘蛛 UA 各跑一遍。

`aa-sandbox.js`：

```js
const fs = require('fs');
const vm = require('vm');

const file = process.argv[2] || 'aa.js';
const UA   = process.argv[3] ||
  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

const made = [];

function mkEl(tag) {
  const el = {
    tagName: String(tag).toUpperCase(),
    attrs: {},
    style: {},
    children: [],
    setAttribute(k, v) { this.attrs[k] = String(v); },
    getAttribute(k) { return this.attrs[k]; },
    appendChild(c) { this.children.push(c); return c; },
    insertBefore(c) { this.children.push(c); return c; },
    removeChild() {},
    set src(v) { this.attrs.src = String(v); if (this.tagName === 'IFRAME') made.push({ src: this.attrs.src, style: this.style, attrs: this.attrs }); },
    get src() { return this.attrs.src; },
    addEventListener() {}, removeEventListener() {},
  };
  if (String(tag).toLowerCase() === 'iframe') made.push({ src: null, style: el.style, attrs: el.attrs, el });
  return el;
}

const locationObj = { href: 'https://example.com/', protocol: 'https:', host: 'example.com', hostname: 'example.com', pathname: '/' };
const doc = {
  createElement: mkEl,
  createTextNode: (t) => ({ textContent: String(t) }),
  getElementById: () => null,
  getElementsByTagName: () => [],
  querySelector: () => null,
  querySelectorAll: () => [],
  addEventListener() {}, removeEventListener() {},
  body: mkEl('body'),
  head: mkEl('head'),
  documentElement: mkEl('html'),
  cookie: '',
  referrer: '',
  location: locationObj,
  readyState: 'complete',
};

const sandbox = {
  document: doc,
  navigator: {
    userAgent: UA,
    platform: 'Win32',
    language: 'zh-CN',
    languages: ['zh-CN'],
    vendor: 'Google Inc.',
    maxTouchPoints: 0,
  },
  location: locationObj,
  console,
  setTimeout: (f) => { try { typeof f === 'function' && f(); } catch (e) {} return 0; },
  setInterval: () => 0,
  clearTimeout() {}, clearInterval() {},
  atob: (s) => Buffer.from(String(s), 'base64').toString('binary'),
  btoa: (s) => Buffer.from(String(s), 'binary').toString('base64'),
  Math, Date, JSON, String, Number, Boolean, Array, Object, RegExp, Error, Promise,
  parseInt, parseFloat, isNaN, encodeURIComponent, decodeURIComponent, escape, unescape,
  screen: { width: 1920, height: 1080 },
  innerWidth: 1920, innerHeight: 1080,
  addEventListener() {}, removeEventListener() {},
};
sandbox.window = sandbox;
sandbox.self = sandbox;
sandbox.globalThis = sandbox;
sandbox.top = sandbox;
sandbox.parent = sandbox;
sandbox.frames = sandbox;

try {
  vm.runInNewContext(fs.readFileSync(file, 'utf8'), sandbox, { timeout: 5000, filename: file });
} catch (e) {
  // 51.la SDK 等外围代码常因缺 API 抛错，忽略；只要 iframe 已被 createElement 就能拿到
  console.error('[!] script threw:', e && e.message);
}

console.log(JSON.stringify(made.filter(m => m.el ? String(m.el.tagName) === 'IFRAME' : !!m.src), null, 2));
```

运行：

```bash
node aa-sandbox.js aa.js "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
node aa-sandbox.js aa.js "Mozilla/5.0 (compatible; Googlebot/2.1; +http://www.google.com/bot.html)"
```

判据：

- 真实浏览器/手机 UA：输出里出现 `iframe`，`src` = `https://<攻击者IP>:<端口>`，`style` 含
  `position:fixed;top:0;left:0;width:100% !important;height:100% !important;max-height: none !important;`；
- 蜘蛛 UA：输出为空（不创建 iframe）→ **cloaking 成立**。

本样本实测输出（移动/桌面两个落地）：

```
https://34.92.123.249:16666   # 移动端
https://34.92.123.249:17777   # 桌面端
```

注入模板（解码后明文）：

```html
<iframe src="..." frameborder="0" style="position:fixed;top:0;left:0;width:100% !important;height:100% !important;max-height: none !important;"></iframe>
```

## 3. 读注入条件（不解码也能核对 UA 名单）

`sjs` 尾部的逻辑是明文（混淆不覆盖这一小段），直接看：

```bash
tail -c 2000 aa.js
# 或
grep -oE '/[^/]*spider[^/]*/i' aa.js
```

本样本明文正则：

```js
var reg = /(Baiduspider|360Spider|YisouSpider|YandexBot|Sogou inst spider|Sogou web spider|Bingbot|Googlebot|spider)/i;
```

并仅在

```js
if (!reg.test(navigator.userAgent)) {
  // var _src = mobile ? 'https://<A>:16666' : 'https://<A>:17777';
  // document.createElement('iframe') ... document.body.appendChild(...)
}
```

时注入。**任何 UA 里带 `spider` 的都会被放行**，这也解释了为什么搜索引擎看到的是正常站、真实用户看到的是劫持页。

## 4. 为什么判定为"线上被写入"而不是浏览器端问题

- 文件由源站以 `200 / 7311B` 直接下发（不是中间人、不是本地插件）；
- 同段多个租户站返回**逐字节相同**的文件（md5 一致）→ 共享模板/共享 docroot 被人写过；
- 首页通过 `<script src="/aa.js">` 主动引入 → 影响所有真实访客，属于站点层面的代码注入。

## 5. 失败/误判的常见原因

| 现象 | 原因 | 处理 |
|---|---|---|
| 拿到代理页/200 但内容不是 JS | 本机 fake-ip/Clash 拦截 | 加 `--noproxy '*'`，并用 `--resolve` 钉源站 |
| 单站 md5 与另一站不同 | 分别为不同构建（索引/密钥不同） | 以行为判据为准：真实 UA 注入 + 蜘蛛 UA 不注入 |
| `made` 为空 | 脚本在更早处抛错（缺 `document.xxx`/`screen`） | 按报错补桩；或加 `try/catch` 后用 §3 的正则 + 手工解码核对 |
| 页面没注入 | UA 命中 `spider` 正则 | 换真实 Chrome/手机 UA |
| `vm` 报 `atob is not defined` | 沙箱缺 `atob/btoa` | 已在本脚本补 |

## 6. 处置建议（取证优先）

1. 用 md5 反查同段/全站群是否同文件 → 确认共享模板或 docroot 被写范围；
2. 排查同类落地点（webshell、后门、被改模板），保留文件与响应头证据；
3. 只做只读取证；**不要探测 iframe 指向的第三方主机**（超出授权范围）。