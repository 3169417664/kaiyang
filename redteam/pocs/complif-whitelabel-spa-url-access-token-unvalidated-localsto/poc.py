#!/usr/bin/env python3
# Complif 白标门户 URL access_token → localStorage 行为取证（Playwright）
# 用法：HTTPS_PROXY=http://user:pass@127.0.0.1:8788 python3 complif_token_url_leak.py <TARGET_HOST>
# 说明：代理凭据从环境变量读，不要写死在脚本里。
import json, os, sys, time
from urllib.parse import urlparse
from playwright.sync_api import sync_playwright

HOST = sys.argv[1] if len(sys.argv) > 1 else "documentacion.example.com"

PROXY = None
if os.environ.get("HTTPS_PROXY"):
    pu = urlparse(os.environ["HTTPS_PROXY"])
    PROXY = {"server": f"{pu.scheme}://{pu.hostname}:{pu.port}",
             "username": pu.username or "", "password": pu.password or ""}

UA = ("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
      "(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36")
blocked = []

def handler(route, request):
    # 只放行目标 host，其余全部 abort：避免外部字体/API 干扰 hydration
    if request.url.startswith(f"https://{HOST}/"):
        route.continue_()
    else:
        blocked.append(request.method + " " + request.url)
        route.abort()

cases = [
    # A 官方链接格式：token 是第二位参数（真实邮件/分享链接就是这个形状）
    f"https://{HOST}/requirement/1?originPage=onboarding_intent&access_token=TESTTOKEN_AAA",
    # B 对照：token 放第一位
    f"https://{HOST}/requirement/1?access_token=TESTTOKEN_BBB&originPage=onboarding_intent",
    # C 任意路由（甚至不存在的路径）是否同样接受 token
    f"https://{HOST}/identity_validation/1/2?access_token=TESTTOKEN_CCC",
    f"https://{HOST}/req-does-not-exist?originPage=onboarding_intent&access_token=TESTTOKEN_DDD",
]

with sync_playwright() as p:
    b = p.chromium.launch(headless=True,
                          proxy=PROXY,
                          args=["--ignore-certificate-errors", "--no-sandbox"])
    ctx = b.new_context(user_agent=UA, ignore_https_errors=True)
    ctx.route("**/*", handler)
    pg = ctx.new_page()
    for u in cases:
        try:
            # 关键：networkidle，不能用 domcontentloaded（会在 hydration 前采样，得到 tok=null 假阴性）
            pg.goto(u, wait_until="networkidle", timeout=60000)
        except Exception as e:
            print("GOTO_ERR", type(e).__name__, str(e)[:160])
        time.sleep(2.5)
        try:
            info = pg.evaluate(
                "() => ({href: location.href, "
                "tok: localStorage.getItem('access_token'), "
                "keys: Object.keys(localStorage)})")
        except Exception as e:
            info = {"eval_err": str(e)[:160]}
        print("CASE", u)
        print("  ->", json.dumps(info, ensure_ascii=False))
        # 判定：
        #  A: tok == TESTTOKEN_AAA 且 'access_token' 仍出现在 href 中 → 写入 + 未剥离（泄漏成立）
        #  B: tok == TESTTOKEN_BBB 但 href 已无 token → 证明确实有剥离逻辑，A 的不剥离是参数次序问题
        #  C/D: tok 被写入 → 令牌注入面覆盖全部路由，不校验路径
    b.close()

print("blocked(non-host):", len(blocked))