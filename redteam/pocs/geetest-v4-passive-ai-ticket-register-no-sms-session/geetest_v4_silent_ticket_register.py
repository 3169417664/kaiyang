#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""GeeTest v4 无感模式取票骨架（task#255 实测）。
captcha_type=ai / captcha_mode=adaptive 时无需任何交互，SDK 自己出真票。
只做 Step1（取票）；Step3 的加密通道与业务字段按目标替换。"""
import json, time
from playwright.sync_api import sync_playwright

BASE       = "https://<target-host>"          # 业务站根
CAPTCHA_ID = "<captchaId>"                     # 从 bundle/init 配置取，不要猜
IFRAME     = "/gt4_iframe.html"                # 同源且加载 gt4.js 的任意页面；没有就用首页
UA = ("Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 "
      "(KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36")
PROXY = {"server": "http://127.0.0.1:18099"}   # 按需；None = 直连

VERIFY = {}
def on_resp(r):
    # 兜底：即使页面不暴露 gt4Captcha，也能从 /verify 响应里直接取 seccode
    if "gcaptcha4.geetest.com" in r.url and "/verify" in r.url:
        try:
            VERIFY["body"] = r.text()
        except Exception:
            pass

def get_ticket(ctx):
    gp = ctx.new_page()
    gp.on("response", on_resp)
    gp.goto(BASE + IFRAME + "?v=%d" % int(time.time() * 1000),
            wait_until="domcontentloaded", timeout=45000)

    # 1) 等 SDK 就绪（gt4.js 来自 static.geetest.com，慢则重载一次）
    for k in range(12):
        time.sleep(1.5)
        try:
            if gp.evaluate("() => typeof initGeetest4") == "function":
                break
        except Exception:
            pass
        if k == 5:
            try: gp.reload(wait_until="domcontentloaded", timeout=30000)
            except Exception: pass

    # 2) 按宿主页协议 init —— 这是触发无感自动校验的关键一步
    gp.evaluate("(cid)=>window.postMessage({type:'init',captchaId:cid,language:'zh'},'*')",
                CAPTCHA_ID)

    # 3) 轮询 getValidate()（通常 10~15s 内出票）
    ticket = None
    for _ in range(20):
        time.sleep(1.5)
        try:
            v = gp.evaluate("""() => { try {
                if (typeof gt4Captcha!=='undefined' && gt4Captcha && gt4Captcha.getValidate) {
                    const r = gt4Captcha.getValidate();
                    return r ? JSON.parse(JSON.stringify(r)) : null;
                }} catch(e){} return null; }""")
        except Exception:
            v = None
        if isinstance(v, dict) and v.get("pass_token"):
            ticket = v
            break

    # 4) 兜底解析 /verify 的 data.seccode
    if ticket is None and VERIFY.get("body"):
        b = VERIFY["body"]
        s = b[b.find("{"): b.rfind(")")] if ")" in b else b
        try:
            ticket = json.loads(s)["data"]["seccode"]
        except Exception:
            pass
    gp.close()
    return ticket

def to_param(ticket):
    """映射为业务 param.geeTest；字段名按目标前端对齐，大小写很关键。"""
    return {
        "captchaId":     ticket["captcha_id"],
        "genTime":       ticket["gen_time"],
        "captchaOutput": ticket["captcha_output"],
        "passToken":     ticket["pass_token"],
        "lotNumber":     ticket["lot_number"],
        "type":          4,
    }

if __name__ == "__main__":
    with sync_playwright() as p:
        b = p.chromium.launch(
            executable_path="/opt/google/chrome/chrome", headless=False,   # 必须 headed
            ignore_default_args=["--enable-automation"],
            args=["--no-sandbox", "--disable-dev-shm-usage", "--disable-gpu",
                  "--disable-blink-features=AutomationControlled",
                  "--ignore-certificate-errors", "--window-size=1366,900"])
        ctx = b.new_context(user_agent=UA, locale="zh-CN", timezone_id="Asia/Shanghai",
                            viewport={"width": 1366, "height": 900},
                            proxy=PROXY, ignore_https_errors=True)
        tk = get_ticket(ctx)
        assert tk and tk.get("pass_token"), "no ticket: 检查 headed/代理/captchaId/风控降级为滑块"
        print(json.dumps(tk, ensure_ascii=False, indent=1))
        print(json.dumps(to_param(tk), ensure_ascii=False, indent=1))
        # 票据单次有效 + 短时效：立刻组装 register v2 并发出去
        b.close()

# ============================== 请求样例 ==============================
# POST https://<target>/<UrlCrypto2加密path>
# x-original-path: /user/user/v2/register
# dt-encrypted: true / dt-encrypt-version: 5 / dt-client-key / dt-sign / dt-timestamp / dt-nonce
# Cookie: <WAF 通行证，若目标有 WAF>
# {
#   "deviceId":"flutterweb-<uuid>", "platform":"4", "appId":"ebpay_flutter",
#   "channelCode":"official", "timestamp":<ms>, "isFromH5":0,
#   "param":{
#     "channelCode":"", "loginName":"<new-user>",
#     "password":"<md5 hex>", "passwordConfirm":"<md5 hex>",
#     "target":"", "type":"3", "versionType":2,
#     "geeTest": { "captchaId":"...", "genTime":"...", "captchaOutput":"...",
#                  "passToken":"...", "lotNumber":"...", "type":4 }
#   }
# }
# 成功: {"code":2000,"data":{"token":"ASDF$<REDACTED>"}}   # 实测 token 长 1259
# 失败对照(伪造票): {"code":4337,"msg":"滑动验证失败，请重试"}
# 失败对照(token 假): {"code":4016,"msg":"登录已过期，请重新登录"}
#
# 会话自检:
#   POST /user/user/v1/u/getUserInfoByUserId  信封顶层 token=<真 token>, param {}
#     -> {"code":2000,"data":{"uid":"...","loginName":"...","mobile":"","email":"","certifiedStatus":0}}
#   POST /eb-web-api/asset/v1/u/getBalance   信封顶层 token=<真 token>, param {}
#     -> {"code":2000,"data":[{"currencyCode":"EB","totalAmount":"0.00"},{"currencyCode":"USDT",...}]}
