#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
app.alpix.io 移动端扫码登录 ?link= 内的 Orderly 设备私钥泄露取证（零真实资产）

?link = base64(JSON {a: 地址, k: Orderly ed25519 seed(base58,32B), i: chainId, n: namespace, t: 过期时间})
页面加载后，应用集成的 Amplitude SDK 会把完整 URL 作为
  event_type = "[Amplitude] Page Viewed"
  event_properties["[Amplitude] Page Location"] = "https://app.alpix.io/?link=<完整 base64>"
上报到 api.eu.amplitude.com；导入完成后 replaceState 清理被 SPA 重定向覆盖，
link 仍留在 address bar / history。

安全约束：link 必须用自建测试地址 + 本地随机 ed25519 seed，且 Amplitude 请求在本地
route 层 abort（0 字节出网），绝不把任何私钥真的发到第三方。
"""
import base64
import json
import secrets
import time

TARGET = "https://app.alpix.io"
MOBILE_UA = ("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) "
             "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1")


def b58encode(b: bytes) -> str:
    alpha = "123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz"
    n = int.from_bytes(b, "big")
    out = ""
    while n:
        n, r = divmod(n, 58)
        out = alpha[r] + out
    pad = len(b) - len(b.lstrip(b"\x00"))
    return alpha[0] * pad + out


def build_link(address: str, seed: bytes, chain_id: int = 1,
               namespace: str = "EVM", ttl: int = 3600) -> str:
    payload = {
        "a": address,
        "k": b58encode(seed),          # Orderly 设备私钥 seed（基58）
        "i": chain_id,
        "n": namespace,
        "t": int(time.time()) + ttl,
    }
    raw = json.dumps(payload, separators=(",", ":")).encode()
    return base64.b64encode(raw).decode()


def main():
    from playwright.sync_api import sync_playwright

    addr = "0x" + secrets.token_hex(20)     # 自建测试地址（不是任何真实用户）
    seed = secrets.token_bytes(32)          # 本地随机 ed25519 seed
    link = build_link(addr, seed)
    captured = []

    with sync_playwright() as p:
        browser = p.chromium.launch(headless=True, args=["--no-sandbox"])
        ctx = browser.new_context(user_agent=MOBILE_UA,
                                  viewport={"width": 390, "height": 844})
        page = ctx.new_page()

        # 关键：在 goto 之前挂路由，拦截所有 amplitude 上报，读 body 后 abort（0 字节出网）
        def on_route(route):
            req = route.request
            if "amplitude.com" in req.url:
                captured.append({"url": req.url, "body": req.post_data})
                route.abort()
            else:
                route.continue_()

        page.route("**/*", on_route)

        page.goto(f"{TARGET}/?link={link}", wait_until="domcontentloaded", timeout=60000)
        page.wait_for_timeout(8000)         # 等 SDK 异步加载并发出 Page Viewed
        href_after = page.evaluate("location.href")
        browser.close()

    hit = [c for c in captured if c.get("body") and "Page Location" in c["body"]]
    print("[*] amplitude packets:", len(captured), "| with Page Location:", len(hit))
    for c in hit:
        print("[*] beacon body:", c["body"][:1000])
    print("[*] location.href after import:", href_after)
    print("[*] link still present in href:", link in href_after)

    # ---- 判据 ----
    if not hit:
        raise SystemExit("NO LEAK: 未捕获 Page Location（UA 非移动端 / SDK 未加载 / 拦截挂太晚）")
    body = hit[0]["body"]
    if link not in body:
        raise SystemExit("PARTIAL: 有上报但 Page Location 不含完整 link")
    dec = json.loads(base64.b64decode(link))
    print("[+] LEAK CONFIRMED. decoded link =", dec)
    print("[+] k 为 32 字节 ed25519 seed（可派生公钥/签交易），t =", dec["t"])


if __name__ == "__main__":
    main()
