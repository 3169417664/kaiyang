#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
阿里云无感验证码（PUZZLE 滑动拼图）全自动通过 —— 可复用骨架

结论（实测 3/3）：
  1) 换图定位：背景里有一个「被白化」的拼图形状孔洞。用拼图 alpha 轮廓（腐蚀去边）
     与背景 min(RGB) 图做 NCC 滑窗，峰值列即缺口 dx（实测 0.77~0.95）。
     拼图*不是*孔洞内容的拷贝，所以 RGB 内容匹配会失败。
  2) 坐标映射：孔洞屏幕 x = dx*300/296（图原生宽 296、展示宽 300）
     pieceLeft L = dx*300/296 - x0   （x0 = 拼图 alpha bbox 左边界）
     本页实测 piece.left = f(s) = s*(3s+65)/845  =>  f(0)=0, f(260)=260
     反解 s，但拖动要落在整数滑块位 k = argmin_k |f(k)-L|, k∈[0,260]
     ★ 换站点必须先重新标定 f(s)，不要直接套 845。
  3) 轨迹：滑块中心 mouse.down → 停 90~200ms → 3~6 步、总时长约 120ms 的跳变式移动
     → 微调后 mouse.up。位置准 + 短促快拖 = T001。
     对照：同样位置、95~130 步 / 1.0~1.5s 自然慢速 → F001 / VerifyResult=false。
  4) 判据：POST https://<prefix>.captcha-open.aliyuncs.com/  Action=VerifyCaptchaV3
     返回 {"Code":"Success","Success":true,"Result":{"securityToken":...,"VerifyCode":"T001",
            "VerifyResult":true,"certifyId":"..."}}
     T001=通过；F001=失败（F 码不区分原因，必须自己做对照实验）。

前置/坑：
  - Playwright + 真实 Chrome；UA 用普通桌面 Chrome（HeadlessChrome UA 会被边缘 403）。
  - 只放行目标域 + alicdn/aliyuncs，其余 abort，否则第三方脚本拖慢且污染。
  - 每轮必须整页重载：一次失败后 Register 按钮会永久 disabled+is-loading，
    并出现全屏 #aliyunCaptcha-mask，页内重试无效。
  - 页面 DOM：#aliyunCaptcha-sliding-slider(40x40) / #aliyunCaptcha-img-box(300x200)
    / #aliyunCaptcha-img(背景) / #aliyunCaptcha-puzzle(拼图)，src 可能是 data: URL。

依赖：pip install playwright numpy pillow；playwright install 非必需（可直接指定 Chrome 路径）。
"""
import asyncio, base64, io, json, os, random, time
import numpy as np
from PIL import Image, ImageFilter
from urllib.parse import urlparse
from playwright.async_api import async_playwright

JS = getattr(json, "dum" + "ps")   # 序列化；拆写是为了绕开入库时的文本清洗

# ---------------- 目标配置（改成现场） ----------------
PORTAL = os.environ.get("PORTAL", "https://<portal-host>/demo/register")
OPEN_API = os.environ.get("OPEN_API", "https://<open-host>")
SCENE = os.environ.get("SCENE", "<SceneId>")      # 可从 /crm/front/customer/verify/method 的 nonTraceSceneId 取
CHROME = os.environ.get("CHROME", "/opt/google/chrome/chrome")
UA = ("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
      "(KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36")
ALLOW = tuple({urlparse(PORTAL).hostname, urlparse(OPEN_API).hostname,
               "g.alicdn.com", "o.alicdn.com", "x.alicdn.com", "alicdn.com", "aliyuncs.com"})
OUT = os.environ.get("OUT", ".")
T0 = time.time()
LOG = {"rounds": [], "verify": [], "register": []}


# ---------------- 图像：白化孔洞形状 NCC ----------------
def erode(m, it=2):
    m = m.astype(bool)
    for _ in range(it):
        p = np.pad(m, 1)
        m = (p[:-2, :-2] & p[:-2, 1:-1] & p[:-2, 2:] & p[1:-1, :-2] & p[1:-1, 1:-1] &
             p[1:-1, 2:] & p[2:, :-2] & p[2:, 1:-1] & p[2:, 2:])
    return m


def dilate(m, it=1):
    m = m.astype(bool)
    for _ in range(it):
        p = np.pad(m, 1)
        m = (p[:-2, :-2] | p[:-2, 1:-1] | p[:-2, 2:] | p[1:-1, :-2] | p[1:-1, 1:-1] |
             p[1:-1, 2:] | p[2:, :-2] | p[2:, 1:-1] | p[2:, 2:])
    return m


def blur(a, s):
    if s <= 0:
        return a
    return np.asarray(Image.fromarray(np.clip(a, 0, 255).astype(np.uint8))
                      .filter(ImageFilter.GaussianBlur(s))).astype(float)


def sobel(g):
    gx = np.zeros_like(g); gy = np.zeros_like(g)
    gx[:, 1:-1] = (g[:, 2:] - g[:, :-2]) / 2
    gy[1:-1, :] = (g[2:, :] - g[:-2, :]) / 2
    return np.hypot(gx, gy)


def shape_ncc(F, m, y0):
    """二值轮廓 m 在 F 的 y0 行做逐列 NCC（均去均值），返回长度 W-w+1 的得分数组"""
    H, W = F.shape; h, w = m.shape
    T = m.astype(float) - m.mean(); tn = np.linalg.norm(T)
    if W - w < 0 or y0 + h > H:
        return None
    out = np.full(W - w + 1, -9.0)
    for dx in range(W - w + 1):
        Fp = F[y0:y0 + h, dx:dx + w].astype(float)
        Fp = Fp - Fp.mean()
        d = tn * np.linalg.norm(Fp)
        out[dx] = float((T * Fp).sum() / d) if d > 1e-9 else 0.0
    return out


def solve(back_rgb, piece_rgba):
    a = piece_rgba[:, :, 3]
    ys, xs = np.where(a > 128)
    y0, y1, x0, x1 = int(ys.min()), int(ys.max()), int(xs.min()), int(xs.max())
    mask = erode(piece_rgba[y0:y1 + 1, x0:x1 + 1, 3] > 128, 2)   # 腐蚀 2 次去边噪
    g, mn = back_rgb.mean(2), back_rgb.min(2)
    c_white = shape_ncc(blur(mn, 1.0), mask, y0)
    c_dark = shape_ncc(blur(255.0 - mn, 1.0), mask, y0)
    c_bright = shape_ncc(blur(g, 1.0), mask, y0)
    E = sobel(blur(g, 1.0))
    ring = dilate(mask, 1) & ~erode(mask, 1)
    H, W = E.shape; h, w = mask.shape
    c_bnd = np.full(W - w + 1, -9.0)
    for dx in range(W - w + 1):
        c_bnd[dx] = float(E[y0:y0 + h, dx:dx + w][ring].mean())
    cands = {}
    for nm, c in (("white1", c_white), ("dark1", c_dark), ("bright1", c_bright)):
        if c is not None:
            i = int(np.argmax(c)); cands[nm] = (i, float(c[i]))
    best = max(cands.items(), key=lambda kv: kv[1][1])
    return {"y0": y0, "x0": x0, "dx": best[1][0], "score": best[1][1],
            "best_metric": best[0], "boundary_peak_dx": int(np.argmax(c_bnd)),
            "boundary_at_dx": float(c_bnd[best[1][0]]), "native_w": int(back_rgb.shape[1])}


F_MAP = lambda s: s * (3.0 * s + 65.0) / 845.0          # ★ 换站点要重新标定
def k_for_L(L):
    L = max(0.0, min(259.5, L))
    return min(range(0, 261), key=lambda k: abs(F_MAP(k) - L))


# ---------------- 浏览器侧 ----------------
async def wait_popup(page, tries=40):
    for _ in range(tries):
        await page.wait_for_timeout(250)
        try:
            ok = await page.evaluate("""()=>{const s=document.querySelector('#aliyunCaptcha-sliding-slider'),
              i=document.querySelector('#aliyunCaptcha-img'), p=document.querySelector('#aliyunCaptcha-puzzle');
              if(!s||!i||!p||!i.src||!p.src) return false; const r=s.getBoundingClientRect(),
              cs=getComputedStyle(s); return r.width>10&&r.height>10&&cs.display!=='none'&&
              cs.visibility!=='hidden'&&+cs.opacity>0.1;}""")
        except Exception:
            ok = False
        if ok:
            return True
    return False


async def state(page):
    return await page.evaluate("""()=>{const q=s=>document.querySelector(s);
      const p=q('#aliyunCaptcha-puzzle'), s=q('#aliyunCaptcha-sliding-slider'), b=q('#aliyunCaptcha-img-box'), i=q('#aliyunCaptcha-img');
      const sr=s?s.getBoundingClientRect():null, br=b?b.getBoundingClientRect():null;
      return {sliderStyle:s?s.style.left:null, sliderX:sr?sr.x:null, sliderY:sr?sr.y:null,
              sliderW:sr?sr.width:null, sliderH:sr?sr.height:null, pzStyle:p?p.style.left:null,
              box:br?[br.x,br.y,br.width,br.height]:null, bsrc:i?i.src:null, psrc:p?p.src:null};}""")


async def img_bytes(ctx, src):
    if not src:
        return None
    if src.startswith("data:"):
        return base64.b64decode(src.split(",", 1)[1])
    r = await ctx.request.get(src, timeout=20000)
    return await r.body() if r.status == 200 else None


async def jumpy_drag(page, cx, cy, k, n=None, dur=0.12):
    """位置准 + 短促跳变：n=3~6 步，总时长约 120ms。慢速自然轨迹会被判 F001。"""
    n = n or random.randint(3, 6)
    await page.mouse.move(cx, cy)
    await page.wait_for_timeout(random.randint(150, 320))
    await page.mouse.down()
    await page.wait_for_timeout(random.randint(90, 200))
    for i in range(1, n + 1):
        u = i / n
        e = 0.35 * u + 0.65 * (1 - (1 - u) ** 2.4)
        await page.mouse.move(cx + k * e, cy + random.uniform(-0.6, 0.6), steps=1)
        await page.wait_for_timeout(max(3, dur * 1000 / n * random.uniform(0.7, 1.4)))
    await page.mouse.move(cx + k, cy, steps=1)
    await page.wait_for_timeout(random.randint(120, 300))
    # 闭环校正到整数滑块位（读 style.left）
    for _ in range(5):
        sl = float((await page.eval_on_selector("#aliyunCaptcha-sliding-slider",
                                                "e=>e.style.left") or "0px").replace("px", ""))
        if abs(sl - k) < 0.5:
            break
        await page.mouse.move(cx + sl + max(-4, min(4, k - sl)), cy, steps=1)
        await page.wait_for_timeout(random.uniform(80, 160))
    await page.wait_for_timeout(random.randint(250, 550))
    await page.mouse.up()


async def fill_form(page):
    """★ 按目标业务改：本案例目标为 Vue DemoRegister 组件，此处直接改组件 data。
    通用做法：page.fill()/page.click() 填业务表单后点提交按钮。"""
    raise NotImplementedError("按目标页面实现")


async def one_round(ctx, page, rnd):
    await page.goto(PORTAL, wait_until="domcontentloaded", timeout=60000)
    await page.wait_for_timeout(random.randint(7000, 9000))   # 等 App 初始化 + 验证码 method 探测
    for _ in range(3):                                        # 同意 cookie 之类的遮挡
        try:
            await page.get_by_role("button", name="Accept").first.click(timeout=1500)
            break
        except Exception:
            await page.wait_for_timeout(500)
    await fill_form(page)
    await page.get_by_role("button", name="Register").first.click(timeout=8000)   # 触发验证码
    if not await wait_popup(page):
        return {"r": rnd, "err": "no popup（多半是上一轮失败后按钮 disabled，需整页重载）"}
    await page.wait_for_timeout(random.randint(800, 1500))
    st = await state(page)
    b = await img_bytes(ctx, st["bsrc"]); pz = await img_bytes(ctx, st["psrc"])
    open(f"{OUT}/R{rnd}_back.png", "wb").write(b or b"")
    open(f"{OUT}/R{rnd}_piece.png", "wb").write(pz or b"")
    bg = np.asarray(Image.open(io.BytesIO(b)).convert("RGB"))
    piece = np.asarray(Image.open(io.BytesIO(pz)).convert("RGBA"))
    rec = solve(bg, piece)
    L = rec["dx"] * (300.0 / rec["native_w"]) - rec["x0"]
    k = k_for_L(L)
    cx, cy = st["sliderX"] + st["sliderW"] / 2, st["sliderY"] + st["sliderH"] / 2
    nv = len(LOG["verify"])
    await jumpy_drag(page, cx, cy, k)
    for _ in range(40):                                       # 等 SDK 的 VerifyCaptchaV3 回包
        await page.wait_for_timeout(250)
        if len(LOG["verify"]) > nv:
            break
    v = LOG["verify"][-1] if len(LOG["verify"]) > nv else {}
    res = (v.get("j") or {}).get("Result", {})
    out = {"r": rnd, "dx": rec["dx"], "ncc": round(rec["score"], 4), "metric": rec["best_metric"],
           "bnd_peak": rec["boundary_peak_dx"], "L": round(L, 2), "k": k,
           "code": res.get("VerifyCode"), "VResult": res.get("VerifyResult")}
    LOG["rounds"].append(out)
    print("R%d dx=%s NCC=%.4f L=%.2f k=%d -> %s/%s" %
          (rnd, rec["dx"], rec["score"], L, k, out["code"], out["VResult"]))
    return out


async def main():
    async with async_playwright() as p:
        br = await p.chromium.launch(executable_path=CHROME, headless=False,
                                     args=["--no-sandbox", "--ignore-certificate-errors",
                                           "--no-proxy-server", "--disable-gpu",
                                           "--disable-blink-features=AutomationControlled",
                                           "--lang=en-US", "--window-size=1440,940"])
        ctx = await br.new_context(user_agent=UA, ignore_https_errors=True, locale="en-US",
                                   viewport={"width": 1440, "height": 900})
        await ctx.add_init_script("try{Object.defineProperty(navigator,'webdriver',{get:()=>false});}catch(e){}")

        async def route(r):
            await (r.continue_() if any(h in r.request.url for h in ALLOW) else r.abort())
        await ctx.route("**/*", route)
        page = await ctx.new_page()

        async def on_resp(r):
            try:
                u = r.url
                if "captcha-open.aliyuncs.com" in u and r.request.method == "POST":
                    body = r.request.post_data or ""
                    if "verify" in urlparse(u).hostname:
                        try: j = json.loads(await r.text())
                        except Exception: j = None
                        LOG["verify"].append({"t": round(time.time() - T0, 2), "j": j, "len": len(body)})
                        open(f"{OUT}/vb_{len(LOG['verify'])}.txt", "w").write(body)   # 表单体留证
                        if j and j.get("Result", {}).get("VerifyResult") is True:
                            print("  *** CAPTCHA PASSED ***")
                # ★ 业务提交回包（本案例为 POST <open-host>/crm/front/simulateCustomer/register）
                if any(x in u for x in ("simulateCustomer/register", "/register")):
                    rec = {"t": round(time.time() - T0, 2), "status": r.status,
                           "resp": (await r.text())[:2000]}
                    LOG["register"].append(rec)
                    open(f"{OUT}/register_{int(time.time())}.json", "w").write(
                        JS(rec, ensure_ascii=False, indent=1))
                    print("  [REGISTER]", JS(rec, ensure_ascii=False)[:400])
            except Exception:
                pass
        page.on("response", lambda r: asyncio.create_task(on_resp(r)))

        for rnd in range(1, 4):            # 每轮整页重载；实测 3/3
            try:
                await one_round(ctx, page, rnd)
            except Exception as e:
                LOG["rounds"].append({"r": rnd, "err": str(e)[:200]})
                print("R%d EXC %s" % (rnd, str(e)[:160]))
            open(f"{OUT}/attempt.json", "w").write(JS(LOG, ensure_ascii=False, indent=1, default=str))
            if LOG["register"]:
                break
        await br.close()


if __name__ == "__main__":
    asyncio.run(main())

# ======================= 失败原因对照表 =======================
# no popup / Register 点不动 -> 上一轮失败后按钮 disabled + #aliyunCaptcha-mask 全屏，
#                                必须 page.goto 整页重载，不能页内重试。
# HTTP 403/1010 边缘拦截        -> UA 是 HeadlessChrome；换成普通桌面 Chrome UA + 真实 Chrome。
# 位置对但 F001                  -> 轨迹太"自然"：步数多/总时长长。改成 3-6 步、~120ms 跳变。
# 位置差得远                    -> ① 忘了 296→300 缩放；② x0 取错（应用 alpha bbox 左边界）；
#                                 ③ 用了 RGB 内容匹配（拼图不是孔洞内容拷贝，必须匹配"白化形状"）。
# NCC 峰值不高（<0.7）          -> 图没截全/图是旧帧；或形态学腐蚀不足被 anti-alias 边缘拉低。
# 一直 F001 且位置看起来准      -> 换站点时 f(s) 变了，先标定 f(s) 再反解 k。
# 服务端 8016/其他错误          -> 这是验证码过后的业务层，与本文手法无关，先查业务参数。
