# 极验 v4 (gcaptcha4) 滑动拼图自动化 — 复现包

## 0. 结论摘要
- 站点把 geetest v4 slide 作为登录唯一人机闸门（图片码分支被 `kaptchcate` 恒 `6022` 关闭）。
- 自动化浏览器（Playwright headful + CDP 真实鼠标事件）一次拖动即通过：
  `data.result=success`、`fail_count=0`、`captcha_args.model_probability=0`、`web_simulator=0`。
- 通过后正常登录取到有效 token，浏览器外只读接口复验 6000。
- 定性：**验证码不构成对凭据强度验证/凭据复用的有效阻断**（low，问题在风控口径）。

## 1. 前置条件
- 独立 Chromium **完整版**（headful，Xvfb 提供 DISPLAY）；不要 `chromium_headless_shell`。
- Playwright + opencv(cv2) + numpy。
- 出口代理（平台代理），本地 8788 端口示例。
- 任务下发的有效代理账号（正文以 `<AGENT_USER>` / `<AGENT_PASS>` 代替）。

## 2. 关键判据
| 阶段 | 期望回显 |
|---|---|
| 面板 | `.geetest_window` 宽度 > 50，`display` 非 none |
| 校验 | `/verify`（或 AES `/xxxx/…validateGeeCheck`）解密后 `data.result=success`，`captcha_args.fail_count=0`、`model_probability=0`、`web_simulator=0` |
| 登录 | `status_code=6000`、`message=登录成功`、`data.token` 非空 |
| 会话有效 | 浏览器外 `POST /agent/api/v1/member/getAgentInfo` + `X-API-TOKEN` → `status_code=6000` |

> 注意：通过后 geetest tips 显示「1.4 秒的速度超过 98% 的用户」属成功的人机性反馈，不是失败。

## 3. 算法要点
1. **双剪影干扰**：背景图常有两个同形剪影（真缺口 + 干扰项，x 差约 90px、y 相同）。只取“最暗块”约 50% 选错。
2. **ypos 纵向约束**：从 `/load` 响应取 `ypos`（退化：`slice.y - window.y`），只保留 `|candY - ypos| <= 8` 的候选。
3. **alpha 掩膜 + 多阈值相对亮度匹配**：`g=gray(bg)`，`loc=blur(g,151)+1`，`rel=g/loc`；`M=(rel<t)` 对 `t∈{0.70,0.75,0.80,0.85,0.90}` 与 `P=(slice.alpha>128)` 做 `TM_CCORR_NORMED` 后求均值，带内最高分为缺口 x。
4. **换算**：`total = x * (bg 显示宽 / 背景图原始宽)`。
5. **轨迹**：走 CDP `Input.dispatchMouseEvent`（isTrusted），26~36 帧 ease-out + 2 次 40~90ms 停顿 + 1.5~3.2px 过冲回正 + ±1.1px 纵向抖动，全程 1.5~2s。`page.mouse.move` 会慢到 3~5s 被判失败。

## 4. 完整脚本（原样保留，凭据已脱敏）

```python
import json, time, os, base64, random, math, traceback, re
import cv2, numpy as np
from playwright.sync_api import sync_playwright

CHROME = "/opt/artex/chrome-cft/157.0.8103.15/chrome-linux64/chrome"
UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36"
PROXY = {"server": "http://127.0.0.1:8788", "username": "<REDACTED>",
         "password": "<REDACTED>"}
WD = "./geetest_work"
os.makedirs(WD + "/prof3", exist_ok=True)
net, attempts = [], []
STEALTH = """
Object.defineProperty(navigator,'webdriver',{get:()=>undefined});
window.chrome = window.chrome || {runtime:{}};
Object.defineProperty(navigator,'languages',{get:()=>['zh-CN','zh','en']});
Object.defineProperty(navigator,'plugins',{get:()=>[{name:'Chrome PDF Plugin'},{name:'Chrome PDF Viewer'},{name:'Native Client'}]});
"""

def fetch_b64(page, url):
    return page.evaluate("""async (u)=>{const r=await fetch(u,{mode:'cors',credentials:'omit'});const ab=await r.arrayBuffer();
      const v=new Uint8Array(ab);let s='';const c=0x8000;for(let i=0;i<v.length;i+=c)s+=String.fromCharCode.apply(null,v.subarray(i,i+c));return btoa(s);}""", url)

def candidates(bb, sb, ypos):
    bg = cv2.imdecode(np.frombuffer(bb, np.uint8), cv2.IMREAD_COLOR)
    sl = cv2.imdecode(np.frombuffer(sb, np.uint8), cv2.IMREAD_UNCHANGED)
    if sl is None or sl.ndim < 3 or sl.shape[2] != 4:
        return []
    g = cv2.cvtColor(bg, cv2.COLOR_BGR2GRAY).astype(np.float32)
    P = (sl[:, :, 3] > 128).astype(np.float32)
    loc = cv2.blur(g, (151, 151)) + 1
    rel = g / loc
    agg = np.zeros(g.shape, np.float32)
    n = 0
    for t in (0.70, 0.75, 0.80, 0.85, 0.90):
        M = (rel < t).astype(np.float32)
        r = cv2.matchTemplate(M, P, cv2.TM_CCORR_NORMED)
        agg[:r.shape[0], :r.shape[1]] += r
        n += 1
    agg /= n
    band = agg.copy()
    lo, hi = max(0, ypos - 8), min(agg.shape[0], ypos + 9)
    band[:lo, :] = 0
    band[hi:, :] = 0
    out = []
    tmp = band.copy()
    for _ in range(3):
        mn, mx, mnl, mxl = cv2.minMaxLoc(tmp)
        if mx <= 0.05:
            for yy in range(lo, hi):
                for xx in range(0, agg.shape[1] - 80):
                    pass
            break
        out.append({"x": int(mxl[0]), "y": int(mxl[1]), "score": float(mx)})
        cv2.circle(tmp, mxl, 28, 0, -1)
        if len(out) >= 2:
            break
    # fallback: if nothing found in the band, take global best two
    if not out:
        tmp = agg.copy()
        for _ in range(2):
            mn, mx, mnl, mxl = cv2.minMaxLoc(tmp)
            out.append({"x": int(mxl[0]), "y": int(mxl[1]), "score": float(mx)})
            cv2.circle(tmp, mxl, 28, 0, -1)
    info = {"bgw": bg.shape[1], "bgh": bg.shape[0], "cands": out, "ypos": ypos}
    return info

def cdp_drag(ctx, page, bx, by, total):
    cdp = ctx.new_cdp_session(page)
    def mv(x, y, extra=None):
        p = {"type": "mouseMoved", "x": round(x, 1), "y": round(y, 1), "button": "none"}
        if extra:
            p.update(extra)
        cdp.send("Input.dispatchMouseEvent", p)
    x0 = bx + random.uniform(-1.0, 1.0)
    y0 = by + random.uniform(-1.0, 1.0)
    mv(x0 - 6, y0 + 5); time.sleep(random.uniform(0.05, 0.12))
    mv(x0, y0); time.sleep(random.uniform(0.10, 0.25))
    cdp.send("Input.dispatchMouseEvent", {"type": "mousePressed", "x": round(x0, 1), "y": round(y0, 1),
                                          "button": "left", "buttons": 1, "clickCount": 1})
    time.sleep(random.uniform(0.06, 0.14))
    n = random.randint(26, 36)
    t0 = time.time()
    pause_at = set(random.sample(range(6, n - 4), 2))
    for i in range(1, n + 1):
        u = i / float(n)
        e = 1 - (1 - u) ** random.uniform(2.1, 2.7)
        x = x0 + total * e + random.uniform(-0.3, 0.3)
        y = y0 + random.uniform(-1.1, 1.1)
        mv(x, y, {"buttons": 1})
        time.sleep(random.uniform(0.006, 0.016))
        if i in pause_at:
            time.sleep(random.uniform(0.04, 0.09))
    # overshoot + settle
    mv(x0 + total + random.uniform(1.5, 3.2), y0 + random.uniform(-1, 1), {"buttons": 1})
    time.sleep(random.uniform(0.03, 0.07))
    mv(x0 + total + random.uniform(-0.5, 0.5), y0 + random.uniform(-1, 1), {"buttons": 1})
    time.sleep(random.uniform(0.10, 0.20))
    cdp.send("Input.dispatchMouseEvent", {"type": "mouseReleased", "x": round(x0 + total, 1),
                                          "y": round(y0, 1), "button": "left", "buttons": 0, "clickCount": 1})
    cdp.detach()
    return (time.time() - t0) * 1000

def logged_in(page):
    u = page.url.lower()
    return ("login" not in u) and ("agenth5" in u)

with sync_playwright() as p:
    b = p.chromium.launch(executable_path=CHROME, headless=False, proxy=PROXY,
                          args=["--no-sandbox", "--disable-dev-shm-usage",
                                "--disable-blink-features=AutomationControlled",
                                "--ignore-certificate-errors", "--start-maximized",
                                "--window-size=1366,900", "--window-position=0,0"])
    ctx = b.new_context(viewport=None, user_agent=UA, ignore_https_errors=True,
                        locale="zh-CN", timezone_id="Asia/Shanghai")
    ctx.add_init_script(STEALTH)
    page = ctx.new_page()
    page.on("request", lambda r: net.append({"t": "req", "m": r.method, "u": r.url,
                                             "h": dict(r.headers), "b": (r.post_data or "")[:4000]}))
    def on_resp(r):
        try:
            ct = (r.headers or {}).get("content-type", "")
            body = r.text()[:4000] if any(k in ct for k in ("json", "text", "html", "javascript")) else ""
        except Exception:
            body = "<na>"
        net.append({"t": "resp", "s": r.status, "u": r.url, "h": dict(r.headers), "b": body})
    page.on("response", on_resp)
    try:
        page.goto("https://agenth5.boyingat01.com/login", wait_until="networkidle", timeout=90000)
        time.sleep(2.5)
        print("TITLE:", page.title())
        inp = page.locator("input")
        inp.nth(0).click(); inp.nth(0).type("<AGENT_USER>", delay=random.randint(60, 110))
        inp.nth(1).click(); inp.nth(1).type("<AGENT_PASS>", delay=random.randint(60, 110))
        inp.nth(1).press("Tab"); time.sleep(0.7)
        for attempt in range(1, 5):
            print("=" * 24, "ATTEMPT", attempt)
            box = page.locator("div[class*=loginBtnGroup]").first.bounding_box()
            opened = False
            for i in range(4):
                page.mouse.move(box['x'] + box['width'] / 2, box['y'] + box['height'] / 2, steps=4)
                time.sleep(random.uniform(0.1, 0.25))
                page.mouse.down(); time.sleep(random.uniform(0.06, 0.12)); page.mouse.up()
                time.sleep(2.3)
                w = page.evaluate("""()=>{const w=document.querySelector('.geetest_window');if(!w)return null;const r=w.getBoundingClientRect();
                    return [r.x,r.y,r.width,r.height,getComputedStyle(w).display];}""")
                print("open", i, w)
                if w and w[2] > 50:
                    opened = True
                    break
            if not opened:
                attempts.append({"attempt": attempt, "err": "panel-not-open"})
                continue
            time.sleep(1.3)
            d = page.evaluate("""() => {
              const m=e=>{ if(!e) return ''; const u=(getComputedStyle(e).backgroundImage||'').match(/url\\("?([^")]+)"?\\)/); return u?u[1]:''; };
              const w=document.querySelector('.geetest_window').getBoundingClientRect();
              const bg=document.querySelector('.geetest_bg').getBoundingClientRect();
              const sl=document.querySelector('.geetest_slice').getBoundingClientRect();
              const bt=document.querySelector('.geetest_btn').getBoundingClientRect();
              return {bgurl:m(document.querySelector('.geetest_bg')), slurl:m(document.querySelector('.geetest_slice_bg')),
                      win:[w.x,w.y,w.width,w.height], bg:[bg.x,bg.y,bg.width,bg.height],
                      slice:[sl.x,sl.y,sl.width,sl.height], btn:[bt.x,bt.y,bt.width,bt.height],
                      tips:(document.querySelector('.geetest_result_tips')||{}).innerText||''};
            }""")
            ypos = None
            for n in reversed(net):
                if n.get("t") == "resp" and "/load?" in n.get("u", "") and "ypos" in (n.get("b") or ""):
                    m2 = re.search(r'"ypos":\s*(-?\d+)', n["b"])
                    if m2:
                        ypos = int(m2.group(1)); break
            if ypos is None:
                ypos = int(round(d["slice"][1] - d["win"][1]))
            dy_chk = d["slice"][1] - d["win"][1]
            print("ypos(%s) slice_dy=%.1f" % (ypos, dy_chk))
            if not d["bgurl"] or not d["slurl"]:
                attempts.append({"attempt": attempt, "err": "no-img"})
                continue
            bb = base64.b64decode(fetch_b64(page, d["bgurl"]))
            sb = base64.b64decode(fetch_b64(page, d["slurl"]))
            open(f"{WD}/60_bg_a{attempt}.png", "wb").write(bb)
            open(f"{WD}/60_sl_a{attempt}.png", "wb").write(sb)
            info = candidates(bb, sb, int(round(dy_chk)))
            print("cands:", json.dumps(info, ensure_ascii=False))
            if not info or not info["cands"]:
                attempts.append({"attempt": attempt, "err": "no-cand"})
                continue
            pick = info["cands"][(attempt - 1) % len(info["cands"])]
            scale = d["bg"][2] / float(info["bgw"])
            total = pick["x"] * scale
            print("pick", pick, "scale=%.4f drag=%.2f" % (scale, total))
            page.screenshot(path=f"{WD}/61_a{attempt}_before.png")
            dur = cdp_drag(ctx, page, d["btn"][0] + d["btn"][2] / 2, d["btn"][1] + d["btn"][3] / 2, total)
            print("drag done in %.0fms" % dur)
            time.sleep(2.8)
            st = page.evaluate("""()=>({tips:(document.querySelector('.geetest_result_tips')||{}).innerText||'',
                vis:(()=>{const w=document.querySelector('.geetest_window');if(!w)return 0;return getComputedStyle(w).display;})()})""")
            print("after:", st, "URL:", page.url)
            page.screenshot(path=f"{WD}/62_a{attempt}_after.png")
            val = [n for n in net if "/verify" in n.get("u", "")]
            attempts.append({"attempt": attempt, "type": "slide", "pick": pick, "drag": total,
                             "dur_ms": round(dur), "ypos": info["ypos"], "tips": st["tips"],
                             "vis": st["vis"], "cands": info["cands"],
                             "verify": (val[-1]["b"][:400] if val else "")})
            json.dump(attempts, open(f"{WD}/65_attempts.json", "w"), ensure_ascii=False, indent=1)
            json.dump(net, open(f"{WD}/66_net.json", "w"), ensure_ascii=False)
            if logged_in(page) and st["vis"] in (0, "none"):
                print("LOGIN OK ->", page.url)
                break
            if st["vis"] in (0, "none") and "成功" not in (st["tips"] or ""):
                print("widget closed, check url")
                time.sleep(2)
                if logged_in(page):
                    break
            # retry: click login button again to reload captcha
            try:
                box2 = page.locator("div[class*=loginBtnGroup]").first.bounding_box()
                page.mouse.click(box2['x'] + box2['width'] / 2, box2['y'] + box2['height'] / 2)
            except Exception as e:
                print("retry click err", str(e)[:80])
            time.sleep(2.2)
        print("FINAL URL:", page.url)
        st = page.evaluate("()=>({ls:Object.fromEntries(Object.entries(localStorage)), ss:Object.fromEntries(Object.entries(sessionStorage)), cookie:document.cookie})")
        json.dump(st, open(f"{WD}/70_storage.json", "w"), ensure_ascii=False, indent=1)
        print("STORAGE:", json.dumps(st, ensure_ascii=False)[:800])
        page.screenshot(path=f"{WD}/71_dashboard.png", full_page=False)
        body = page.evaluate("()=>document.body.innerText.slice(0,500)")
        print("BODY:", body.replace("\n", " | ")[:300])
        # find the login request/response in net
        logins = [n for n in net if n.get("t") == "resp" and "member/login" in n.get("u", "")]
        json.dump(logins, open(f"{WD}/72_login_resp.json", "w"), ensure_ascii=False, indent=1)
        if logins:
            print("LOGIN RESP:", logins[-1]["u"], logins[-1]["s"], (logins[-1]["b"] or "")[:300])
        lreq = [n for n in net if n.get("t") == "req" and "member/login" in n.get("u", "")]
        json.dump(lreq, open(f"{WD}/73_login_req.json", "w"), ensure_ascii=False, indent=1)
        if lreq:
            print("LOGIN REQ:", lreq[-1]["u"], json.dumps(lreq[-1]["h"], ensure_ascii=False)[:300], (lreq[-1]["b"] or "")[:200])
    except Exception:
        traceback.print_exc()
    json.dump(net, open(f"{WD}/66_net.json", "w"), ensure_ascii=False)
    json.dump(attempts, open(f"{WD}/65_attempts.json", "w"), ensure_ascii=False, indent=1)
    time.sleep(1)
    ctx.close(); b.close()
print("DONE")
```

## 5. 本次实测回显（脱敏）
```json
// validateGeeCheck（AES 信道解密后）
{"data":{"result":"success","reason":"","captcha_args":{"used_type":"slide","scene":"Sign-up",
 "model_probability":0,"web_simulator":0,"ip_overtime":0}},"message":"查询成功","status_code":6000}

// login
{"data":{"id":2443010,"inviteCode":"<REDACTED>","token":"<REDACTED>","..."},"message":"登录成功","status_code":6000}

// 浏览器外只读复验
/* curl -H 'X-API-TOKEN: <REDACTED>' -H 'X-API-CLIENT: agent_h5' -H 'X-API-SITE: 9037' \
        -d '{}' https://<HOST>/agent/api/v1/member/getAgentInfo */
{"data":{"id":1543373,"memberId":2443010,"name":"<AGENT_USER>","subMembers":"15","..."},"message":"成功","status_code":6000}
```

## 6. 同族背景（不要混淆的两条路线）
- 「真解滑块」（本条）：浏览器内解图 + CDP 轨迹，geetest 自己判过，任何站点通用。
- 「API 层伪造 validateGeeCheck」：随机 `lot_number` + 假 `pass_token` 直接判过（另一条独立条目）。本条目标上该通道已收紧为 `6005 pass_token error`，说明服务端加了校验；这不代表其他同族站点同样已修，打新目标时两条都要单独试。
- 图片码分支：`POST /…/member/kaptchcate` 恒 `6022`（强制极验），不要去试图片码。

## 7. 产物
原始脚本与过程截图：`b15_solve.py`、`{60_bg_a*.png,60_sl_a*.png,61_a*_before.png,62_a*_after.png,65_attempts.json,66_net.json}`。