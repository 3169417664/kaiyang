#!/usr/bin/env python3
# =====================================================================
# CF Managed Challenge / Turnstile 自动化求解（修复 "No available adapters"）
# 适用形态：全站 Cloudflare Managed Challenge 的站点（实测 mm555.co 白标盘 vhost）
#
# 【根因】headless/简单伪装方案卡死 "No available adapters" 无限「请稍候」并非不可解：
#   ① Chrome-for-Testing 引擎的 navigator.userAgentData / Sec-CH-UA 品牌为
#      Chromium/Chrome For Testing，与伪造的 Chrome UA 不一致 → 触发 Turnstile 一致性检测；
#   ② navigator.credentials / PublicKeyCredential 探测桩缺失。
#
# 【前置条件】
#   - playwright 1.64.1 + 完整 chromium（Chrome for Testing 159 实测；headless_shell 不行）
#   - xvfb-run 可用（必须 headed，headless 会被识别）
#   - 浏览器必须直连目标：脚本内清空代理 env + --no-proxy-server（经 mitm 代理破坏 TLS 指纹）
#   - 本机无 IPv6 时：--host-resolver-rules=MAP *.challenges.cloudflare.com <IPv4>
#     （dig +short A challenges.cloudflare.com 取一个，如 104.18.94.41）
#
# 【求解】xvfb-run -a -s "-screen 0 1366x800x24" python3 cf_solve_v3.py
#   实测 ~90s 内（第 2 次 page.mouse 真实坐标点击 turnstile iframe checkbox 后）签发 cf_clearance
#   成功标志：输出 [+] GOT cf_clearance，cookie 落盘 cf_clearance.json（含 ua 供复用）
#
# 【复用判据】（cf_clearance 绑定 出口IP + UA，缺一不可）
#   curl --noproxy '*' -A "<cf_clearance.json 里的 UA>" \
#        -b "cf_clearance=<值>; __cf_bm=<值>" https://<目标>/
#   - 响应无 cf-mitigated 头 = 已穿 CF 层（哪怕仍是 403，那是源站自己的拦截层，如 geo 页/IP 黑名单页）
#   - 对照：同请求不带 cookie → 403 + cf-mitigated: challenge（CF 挑战页）
#   - 证伪条件：带 cookie 复测仍返回 cf-mitigated: challenge → cookie 已失效，重跑求解
#   【时效】实测复用窗口仅十几分钟量级（17:33Z 签发的 cookie 17:45Z 仍有效；
#     另一组 17:25Z 的 cookie ~8 分钟后即失效）——每次使用前必须现测，不能攒着用
#
# 【失败常见原因】
#   1. 又见 "No available adapters"：UA 与 sec-ch-ua/navigator.userAgentData 品牌不一致，
#      或用了 headless_shell / 缺 credentials 桩 → 照搬本脚本 STEALTH 段
#   2. 挑战域解析失败：无 IPv6 主机未加 DNS MAP
#   3. 复用时走了代理（--noproxy 漏了 / 代理 env 没清）：TLS 指纹对不上直接作废
#   4. 换了出口 IP 或 UA：cf_clearance 立即失效
#   5. 过了 CF 仍 403：CF 层之外源站还有独立拦截层（实测该源站：
#      a) geo 中间件按 TCP 对端地区判定，伪造 XFF/CF-IPCountry 26 国码全部无效；
#      b) 登录失败 IP 黑名单页，共享代理出口常已被拉黑）。这两层与 CF 无关，需换干净出口。
# =====================================================================
import os, time, json, sys
for k in ["http_proxy","https_proxy","all_proxy","HTTP_PROXY","HTTPS_PROXY","ALL_PROXY","no_proxy","NO_PROXY"]:
    os.environ.pop(k, None)

from playwright.sync_api import sync_playwright

TARGET = "https://9299967204-xy8.mm555.co/"          # 换目标只改这里
EXE = "/root/.cache/ms-playwright/chromium-1255/chrome-linux64/chrome"
UA = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/159.0.0.0 Safari/537.36"
OUT = "."

STEALTH = r"""
// webdriver
Object.defineProperty(navigator, 'webdriver', {get: () => undefined});
// userAgentData 品牌与 UA 一致（Chrome for Testing 引擎默认报 Chromium/Chrome For Testing 品牌 -> CF 一致性检测）
const brands = [{brand:'Not=A?Brand', version:'24'},{brand:'Chromium', version:'159'},{brand:'Google Chrome', version:'159'}];
if (!(navigator.userAgentData && navigator.userAgentData.brands && navigator.userAgentData.brands.some(b=>b.brand==='Google Chrome'))) {
  const uad = {
    brands: brands,
    mobile: false,
    platform: 'Linux',
    toJSON(){ return {brands, mobile:false, platform:'Linux'}; },
    getHighEntropyValues(hints){
      const h = {};
      hints.forEach(k=>{ h[k] = ({architecture:'x86', bitness:'64', model:'', platformVersion:'13.0.0',
        uaFullVersion:'159.0.0.0', fullVersionList:brands, platform:'Linux', mobile:false,
        wow64:false, formFactors:['Desktop']})[k]; });
      return Promise.resolve(h);
    }
  };
  Object.defineProperty(navigator, 'userAgentData', {get: () => uad, configurable: true});
}
// chrome 对象
window.chrome = window.chrome || {};
window.chrome.runtime = window.chrome.runtime || {connect:()=>{}, sendMessage:()=>{}};
window.chrome.csi = window.chrome.csi || (()=>({startE:Date.now(), onloadT:Date.now(), pageT:1000, tran:15}));
window.chrome.loadTimes = window.chrome.loadTimes || (()=>({requestTime: Date.now()/1000, startLoadTime: Date.now()/1000,
  commitLoadTime: Date.now()/1000, finishDocumentLoadTime: Date.now()/1000, finishLoadTime: Date.now()/1000,
  firstPaintTime: Date.now()/1000, firstPaintAfterLoadTime: 0, navigationType:'Other', wasFetchedViaSpdy:true,
  wasNpnNegotiated:true, npnNegotiatedProtocol:'h2', wasAlternateProtocolAvailable:false,
  connectionInfo:'h2'}));
// permissions 一致性
const origQuery = window.Notification && Notification.permission !== undefined ? Notification.permission : 'default';
window.Notification = window.Notification || function(t){ this.title=t; };
Object.defineProperty(window.Notification, 'permission', {get: () => 'default', configurable: true});
// WebAuthn / credentials 适配器桩：Turnstile 探测 navigator.credentials 可用性，
// 缺失即报 No available adapters；存在但不支持平台认证器时应 resolve/reject 干净地失败而不是抛 undefined
if (!navigator.credentials || !window.PublicKeyCredential) {
  const cred = {
    create(o){ return Promise.reject(new DOMException('The operation either timed out or was not allowed.','NotAllowedError')); },
    get(o){ return Promise.reject(new DOMException('The operation either timed out or was not allowed.','NotAllowedError')); },
    store(){ return Promise.resolve(undefined); },
    preventSilentAccess(){ return Promise.resolve(); }
  };
  try { Object.defineProperty(navigator, 'credentials', {get:()=>cred, configurable:true}); } catch(e){}
  if (!window.PublicKeyCredential) {
    class PKC {};
    PKC.prototype.toJSON = function(){ return {}; };
    PKC.isUserVerifyingPlatformAuthenticatorAvailable = () => Promise.resolve(false);
    PKC.isConditionalMediationAvailable = () => Promise.resolve(false);
    try { Object.defineProperty(window, 'PublicKeyCredential', {value: PKC, configurable:true, writable:true}); } catch(e){}
  }
}
// 插件与语言
Object.defineProperty(navigator, 'plugins', {get: () => {
  const arr = [1,2,3,4,5].map(()=>({length:0}));
  arr.item = i=>arr[i]; arr.namedItem = i=>arr[i]; arr.refresh=()=>{};
  return arr;
}, configurable:true});
Object.defineProperty(navigator, 'languages', {get: () => ['en-US','en'], configurable:true});
Object.defineProperty(navigator, 'hardwareConcurrency', {get: () => 8, configurable:true});
Object.defineProperty(navigator, 'deviceMemory', {get: () => 8, configurable:true});
// WebGL 厂商
const gp = WebGLRenderingContext.prototype.getParameter;
WebGLRenderingContext.prototype.getParameter = function(p){
  if (p===37445) return 'Google Inc. (NVIDIA)';
  if (p===37446) return 'ANGLE (NVIDIA, NVIDIA GeForce GTX 1650 Direct3D11 vs_5_0 ps_5_0, D3D11)';
  if (p===7936) return 'Google Inc. (NVIDIA)';
  return gp.apply(this,[p]);
};
"""

CH = {
    "sec-ch-ua": '"Not=A?Brand";v="24", "Chromium";v="159", "Google Chrome";v="159"',
    "sec-ch-ua-mobile": "?0",
    "sec-ch-ua-platform": '"Linux"',
}

def frame_dump(page, tag):
    for f in page.frames:
        if "challenges.cloudflare.com" in f.url or "turnstile" in f.url:
            try:
                txt = f.evaluate("() => document.body ? document.body.innerText.slice(0,300) : ''")
                print(f"[{tag}] TS-IFRAME {f.url[:100]!r} TEXT={txt!r}", flush=True)
            except Exception as e:
                print(f"[{tag}] TS-IFRAME {f.url[:100]!r} ERR={str(e)[:80]}", flush=True)

with sync_playwright() as p:
    browser = p.chromium.launch(
        executable_path=EXE, headless=False, proxy=None,
        args=["--no-sandbox", "--disable-blink-features=AutomationControlled",
              "--disable-dev-shm-usage", "--ignore-certificate-errors",
              "--window-size=1366,800", "--window-position=0,0",
              "--lang=en-US", "--no-proxy-server", "--no-first-run", "--no-default-browser-check",
              "--disable-infobars",
              "--host-resolver-rules=MAP *.challenges.cloudflare.com 104.18.94.41, MAP challenges.cloudflare.com 104.18.94.41"])
    ctx = browser.new_context(user_agent=UA, locale="en-US", ignore_https_errors=True,
                              viewport={"width": 1366, "height": 800},
                              extra_http_headers={
                                  "Accept-Language": "en-US,en;q=0.9",
                                  **CH})
    ctx.add_init_script(STEALTH)
    page = ctx.new_page()
    page.goto(TARGET, wait_until="domcontentloaded", timeout=60000)
    page.bring_to_front()
    print("LOADED title=", page.title(), flush=True)

    deadline = time.time() + 150
    clicked = 0
    got = None
    while time.time() < deadline:
        # 找 turnstile iframe 并点 checkbox 区域（iframe 左上 30px 偏移处，用 page.mouse 真实坐标而非 element.click()）
        if clicked < 3:
            try:
                for f in page.frames:
                    if "/cdn-cgi/challenge-platform/" in f.url or "challenges.cloudflare.com" in f.url:
                        el = None
                        try:
                            el = f.frame_element()
                        except Exception:
                            continue
                        bb = el.bounding_box()
                        if bb and bb["width"] > 40 and bb["height"] > 40:
                            page.mouse.move(bb["x"] + 28, bb["y"] + bb["height"]/2)
                            time.sleep(0.6)
                            page.mouse.click(bb["x"] + 28, bb["y"] + bb["height"]/2)
                            clicked += 1
                            print(f"[*] clicked turnstile iframe #{clicked} at ({bb['x']+28:.0f},{bb['y']+bb['height']/2:.0f})", flush=True)
                            time.sleep(2)
                            break
            except Exception as e:
                pass
        cookies = {c["name"]: c["value"] for c in ctx.cookies()}
        if "cf_clearance" in cookies:
            got = cookies["cf_clearance"]
            print("[+] GOT cf_clearance", flush=True)
            break
        t = page.title()
        if t and "moment" not in t.lower() and "稍候" not in t:
            print("[+] challenge passed, title:", t, flush=True)
            break
        time.sleep(3)
        if clicked and clicked % 1 == 0 and time.time() % 15 < 3:
            frame_dump(page, "diag")

    frame_dump(page, "final")
    cookies = [{"name": c["name"], "value": c["value"], "domain": c["domain"], "path": c.get("path","/")} for c in ctx.cookies()]
    print("FINAL_TITLE:", page.title())
    print("COOKIES_JSON:", json.dumps(cookies))
    if got:
        with open(os.path.join(OUT, "cf_clearance.json"), "w") as fo:
            json.dump({"ua": UA, "sec_ch_ua": CH, "cf_clearance": got,
                       "__cf_bm": next((c["value"] for c in cookies if c["name"]=="__cf_bm"), None),
                       "route": "direct", "ts": time.strftime("%FT%TZ", time.gmtime())}, fo)
        print("SAVED cf_clearance.json", flush=True)
    browser.close()