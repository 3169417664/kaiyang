# -*- coding: utf-8 -*-
"""
阿里云 WAF 第二层 SLIDING 滑块自动化通过 + acw_sc__v3 通行证复用 —— 可复用骨架
（task#255 实测 1/1 T001，附无 Cookie 对照）

■ 攻击面识别
  页面 title 正常、Cookie 只有 acw_tc / version / ssxmod_itna*，随便发一个 POST 就被
  替换成 16KB 左右的 aliyun_waf_aa 挑战页，DOM 出现：
      #aliyunCaptcha-sliding-body      width=320
      #aliyunCaptcha-sliding-slider    40x40，文案「请按住滑块，拖动到最右边」
  即 CaptchaType=SLIDING，SDK 会向
      https://<随机前缀>-verify.captcha-open-southeast.aliyuncs.com/
      参数 Action=VerifyCaptchaV2 & SceneId=<scene> & CertifyId=<id>
  校验。★注意是 VerifyCaptchaV2，不是业务层的 VerifyCaptchaV3（见知识库 id 762）。

■ 通过判据
  POST 回包 {"Code":"Success","Success":true,
             "Result":{"VerifyCode":"T001","VerifyResult":true,...}}
  T001=过，F001=失败（不区分原因，必须自己留对照）。

■ 通行证判据
  挑战页自身重放原请求 → HTTP 542, content-length: 0, via: 1.1 google,
    Set-Cookie: acw_sc__v3=<32hex>;path=/;HttpOnly;Max-Age=1800
  542 不是失败，是通过后的正常下发；拿到后 30 分钟内同一 UA/会话的 POST 免挑战。

■ 轨迹要点（最值钱的一条）
  位置准 + 短促跳变。目标距离就是 dist = bodyW - sliderW（滑到底，无需图像识别）。
  4 段、步间 3~8ms、闭合校正到 style.left=dist、停 150~350ms 再 mouseup。
  对照组：同样落位、80~160ms/步的自然慢轨迹 → 一律 F001。

■ 前置
  真实 Chrome + Playwright + 能过第一层 reCAPTCHA 的 HTTP 代理；
  全新 browser context（不要复用旧 storage_state）。
"""
import json, os, random, re, sys, time
from playwright.sync_api import sync_playwright

# ---------------- 现场参数 ----------------
BASE   = os.environ.get("BASE", "https://<target-host>")
PROXY  = {"server": os.environ.get("PROXY", "http://127.0.0.1:18099")}
CHROME = os.environ.get("CHROME", "/opt/google/chrome/chrome")
UA = ("Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 "
      "(KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36")
# 每会话随机的 aa wire path + 第一次被拦时抓到的 text/plain body（d=<cipher_body>）
WIRE = os.environ.get("WIRE", "/<random-wire-path>")
BODY = os.environ.get("BODY", "<cipher_body>")
# 通过后用来验证"是否真到达应用层"的 GET/POST（换成目标自己的接口）
PROBE_PATH = os.environ.get("PROBE_PATH", "/gw/user/serverTime")
PROBE_BODY = os.environ.get("PROBE_BODY", "{}")
OUT = os.environ.get("OUT", ".")

JS_SUBMIT = """(it)=>{const f=document.createElement('form');f.method='POST';f.action=it.action;
f.enctype='text/plain';const i=document.createElement('input');i.type='hidden';i.name=it.field;
i.value=it.body;f.appendChild(i);f.style.display='none';document.body.appendChild(f);f.submit();
return 'submitted';}"""

JS_FETCH = """async (a)=>{const ac=new AbortController();const tm=setTimeout(()=>ac.abort(),8000);
try{const r=await fetch(a.p,{method:'POST',headers:{'content-type':'application/json',
'accept':'application/json'},body:a.b,signal:ac.signal});let t='';try{t=(await r.text()).slice(0,300)}
catch(e){t='<body err '+String(e)+'>'}return {s:r.status,len:t.length,t:t}}
catch(e){return {err:String(e)}}finally{clearTimeout(tm)}}"""

VERIFY = {"code": None, "body": None, "raw": None}
REPLAY = {}

def on_resp(r):
    u = r.url
    if "captcha-open" in u and "-verify." in u and r.request.method == "POST":
        try:
            b = r.text(); VERIFY["raw"] = b
            VERIFY["code"] = json.loads(b)["Result"]["VerifyCode"]
        except Exception:
            VERIFY["body"] = "<parse err>"
    if "u_atoken" in u and r.request.method == "POST":
        try:
            REPLAY["status"] = r.status
            REPLAY["headers"] = {k.lower(): v for k, v in r.all_headers().items()}
        except Exception:
            pass

def land(page, timeout_s=30):
    """用页面内 form 触发一个本来会被 aa 拦的 POST，落到挑战页。"""
    page.evaluate(JS_SUBMIT, {"action": WIRE, "field": "d", "body": BODY})
    t0 = time.time()
    while time.time() - t0 < timeout_s:
        time.sleep(1.2)
        try:
            if page.evaluate("()=>!!document.querySelector('#aliyunCaptcha-sliding-slider')"):
                return True
        except Exception:
            pass
    return False

def solve_slide(page):
    """★核心：位置准 + 4 段短促跳变。返回 dict(dist, box)。"""
    box = page.evaluate("""()=>{
      const s=document.querySelector('#aliyunCaptcha-sliding-slider');
      const b=document.querySelector('#aliyunCaptcha-sliding-body');
      if(!s||!b) return null;
      const r=s.getBoundingClientRect(), br=b.getBoundingClientRect();
      return {x:r.x,y:r.y,w:r.width,h:r.height,bodyW:br.width};
    }""")
    if not box:
        return None
    cx, cy = box["x"] + box["w"]/2, box["y"] + box["h"]/2
    dist = box["bodyW"] - box["w"]          # 滑到底，不做图像识别
    page.mouse.move(cx, cy, steps=1); time.sleep(random.uniform(0.05, 0.10))
    page.mouse.down()
    for frac, dy in ((0.42, 0), (0.72, 1), (0.91, -1), (1.0, 0)):
        page.mouse.move(cx + dist*frac, cy + dy, steps=1)
        time.sleep(random.uniform(0.003, 0.008))   # ★ 3~8ms，快
    # 闭环校正：SDK 会按 style.left 记账，落到整数位才稳
    for _ in range(5):
        cur = page.evaluate("""()=>{const e=document.querySelector('#aliyunCaptcha-sliding-slider');
                                  return e?parseFloat(e.style.left||'-1'):-1;}""")
        if cur < 0 or abs(dist - cur) < 1:
            break
        page.mouse.move(cx + cur + max(-4, min(4, dist - cur)), cy, steps=1)
        time.sleep(random.uniform(0.03, 0.08))
    time.sleep(random.uniform(0.15, 0.35))        # ★ 停一下再松手
    page.mouse.up()
    return {"dist": dist, "box": box}

def main():
    with sync_playwright() as p:
        b = p.chromium.launch(executable_path=CHROME, headless=False,
            ignore_default_args=["--enable-automation"],
            args=["--no-sandbox", "--disable-dev-shm-usage", "--disable-gpu",
                  "--disable-blink-features=AutomationControlled",
                  "--ignore-certificate-errors", "--window-size=1366,900"])
        ctx = b.new_context(user_agent=UA, locale="zh-CN", timezone_id="Asia/Shanghai",
                            viewport={"width": 1366, "height": 900},
                            proxy=PROXY, ignore_https_errors=True)
        pg = ctx.new_page(); pg.on("response", on_resp)
        pg.goto(BASE + "/", wait_until="commit", timeout=60000)

        # Step1 等第一层 reCAPTCHA 自动过（title 恢复正常品牌名）
        gate = False
        for _ in range(40):
            time.sleep(3)
            try: ti = pg.title()
            except Exception: ti = ""
            if ti and "aliyun" not in ti.lower() and ti != "": gate = True; break
        print("GATE", gate, flush=True)
        if not gate:
            b.close(); sys.exit(0)

        # Step2 触发第二层 + Step3 过滑块（失败就整页重载重来）
        solved = False
        for attempt in range(1, 4):
            if attempt > 1:
                pg = ctx.new_page(); pg.on("response", on_resp)
                pg.goto(BASE + "/", wait_until="commit", timeout=60000); time.sleep(2)
            if not land(pg):
                print("attempt", attempt, "no slider", flush=True); continue
            time.sleep(1.5)
            info = solve_slide(pg)
            print("attempt", attempt, "drag", info, flush=True)
            for _ in range(20):
                time.sleep(1.5)
                if VERIFY["code"]: break
            print("VERIFY", VERIFY["code"], (VERIFY["raw"] or "")[:200], flush=True)
            if VERIFY["code"] == "T001":
                solved = True; break
            VERIFY["code"] = None; VERIFY["raw"] = None

        time.sleep(6)   # 等挑战页自身重放，拿 542 + Set-Cookie
        print("SOLVED", solved, "REPLAY", json.dumps(REPLAY, ensure_ascii=False)[:300], flush=True)
        ck = {c["name"]: c["value"][:16] for c in ctx.cookies()}
        print("COOKIES", json.dumps(ck, ensure_ascii=False), flush=True)
        has_pass = any(c["name"] == "acw_sc__v3" for c in ctx.cookies())
        print("HAS_acw_sc__v3", has_pass, flush=True)

        # Step4 复用：只要 Cookie，在页面上下文里 POST 业务接口
        if solved and has_pass:
            r = pg.evaluate(JS_FETCH, {"p": PROBE_PATH, "b": PROBE_BODY})
            print("PROBE_WITH_COOKIE", json.dumps(r, ensure_ascii=False)[:400], flush=True)

        json.dump({"solved": solved, "verify": VERIFY, "replay": REPLAY,
                   "cookies": [c["name"] for c in ctx.cookies()],
                   "storage_state": ctx.storage_state()},
                  open(os.path.join(OUT, "slide_result.json"), "w", encoding="utf-8"),
                  ensure_ascii=False, indent=1)
        b.close()

if __name__ == "__main__":
    main()

# ============================ 判据 / 排错 ============================
# VerifyCaptchaV2 → T001/VerifyResult=true         : 人机校验已过（唯一有效判据）
# VerifyCaptchaV2 → F001                            : 轨迹或落位不对，先查下面三条
#   · 速度太快/太慢都不是：必须 4 段左右、步间 3~8ms、总时长 ~120ms，再停 150~350ms 松手
#     实测自然慢速（80~160ms/步）即便落位几乎相同也一律 F001
#   · 落位：dist = bodyW - sliderW；松手前读 #aliyunCaptcha-sliding-slider.style.left 闭环到 dist
#   · 必须真的有 mouse.down()/up()，只 move 不会触发 VerifyCaptchaV2
# HTTP 542 + content-length:0 + Set-Cookie acw_sc__v3(Max-Age=1800) : 正常下发，不是错误
# 无 acw_sc__v3 的新会话同一 POST → 200 text/html、body 流不结束           : 这是 aa 挑战页（对照组）
# 页面回「验证通过!」后 6~8s 内才出现 542，别提前收工
# 边缘 403 / 1010                                                          : UA 是 HeadlessChrome，换真实 Chrome + 桌面 UA
# 复用旧 storage_state 后仍被挑战                                          : acw_sc__v3 过期(30min)或与 gate 会话不匹配，重跑一遍
#
# 局限（务必写进报告，别吹）：
#   acw_sc__v3 只让请求到达源站真实路由，不解业务鉴权；本例字面 /eb-web-api/... 通过后为
#   404 + SPA 兜底，旧会话捕获的 wire path 带 dt-*/x-original-path 重放仍 542。
#   拿到通道之后仍需自行摸清真实 API 路径与鉴权。