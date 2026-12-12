#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
app.alpix.io 移动端 ?link= 静默导入 Orderly 设备 key（无确认 / 不绑定会话钱包）

?link = base64(JSON {a: address, k: ed25519 seed(base58,32B), i: chainId,
                     n: chainNamespace, t: 过期时间})
移动端且未连接钱包时，页面 useEffect 自动执行 importOrderlyKey，
不弹任何确认、不校验 a 是否等于当前会话/已连接钱包，
直接把 {a,k} 安装为本地交易签名 key 并写入 localStorage：
  orderly_mainnet_address              = a
  orderly_mainnet_<a>                  = {"orderlyKey": k, "accountId": "..."}

安全约束：k 必须是本地随机 seed，a 必须是自建测试地址；
Orderly 校验端点一律本地 mock，绝不发起真实签名/下单/写请求。
"""
import base64
import json
import secrets
import sys
import time

TARGET = "https://app.alpix.io"
MOBILE_UA = ("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) "
             "AppleWebKit/605.1.15 (KHTML, like Gecko) "
             "Version/17.0 Mobile/15E148 Safari/604.1")

B58_ALPHA = "123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz"


def b58encode(b: bytes) -> str:
    n = int.from_bytes(b, "big")
    out = ""
    while n:
        n, r = divmod(n, 58)
        out = B58_ALPHA[r] + out
    pad = len(b) - len(b.lstrip(b"\x00"))
    return B58_ALPHA[0] * pad + out


def build_link(address: str, seed: bytes, ttl: int = 3600,
               chain_id: int = 1, namespace: str = "EVM") -> str:
    payload = {
        "a": address,
        "k": b58encode(seed),
        "i": chain_id,
        "n": namespace,
        "t": int(time.time()) + ttl,
    }
    raw = json.dumps(payload, separators=(",", ":")).encode()
    return base64.b64encode(raw).decode()


def mock_orderly(route):
    """只 mock Orderly 的账户/密钥校验；其它请求照常放行。
    真实链路中 key 由桌面端签名生成，服务端天生返回 ACTIVE；
    这里用随机 seed 自建，必须 mock 才能越过 key_status 门控。"""
    u = route.request.url
    if "api.orderly.org" not in u:
        route.continue_()
        return
    if "/v1/get_account" in u:
        body = {"success": True,
                "data": {"account_id": "0xLOCALTESTACCOUNT",
                         "broker_id": "alpix"}}
    elif "/v1/get_orderly_key" in u:
        body = {"success": True,
                "data": {"key_status": "ACTIVE"}}
    else:
        body = {"success": True, "data": {}}
    route.fulfill(status=200, content_type="application/json",
                  body=json.dumps(body))


def probe(links):
    from playwright.sync_api import sync_playwright
    with sync_playwright() as p:
        browser = p.chromium.launch(headless=True, args=["--no-sandbox"])
        ctx = browser.new_context(user_agent=MOBILE_UA,
                                  viewport={"width": 390, "height": 844})
        page = ctx.new_page()
        dialogs = []
        page.on("dialog", lambda d: (dialogs.append(d.message), d.dismiss()))
        page.route("**/*", mock_orderly)

        results = []
        for link in links:
            page.goto(f"{TARGET}/?link={link}",
                      wait_until="domcontentloaded", timeout=60000)
            page.wait_for_timeout(13000)  # 实测 ~13s 完成导入并跳转
            snap = page.evaluate("""() => {
                const o = {};
                for (let i = 0; i < localStorage.length; i++) {
                    const k = localStorage.key(i);
                    if (k.startsWith('orderly_')) o[k] = localStorage.getItem(k);
                }
                return {href: location.href, ls: o};
            }""")
            snap["dialogs"] = list(dialogs)
            results.append(snap)
        browser.close()
        return results


def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else "single"
    a1 = "0x" + secrets.token_hex(20)
    k1 = secrets.token_bytes(32)
    link1 = build_link(a1, k1)

    if mode == "switch":
        a2 = "0x" + secrets.token_hex(20)
        k2 = secrets.token_bytes(32)
        link2 = build_link(a2, k2)
        out = probe([link1, link2])
        for i, s in enumerate(out, 1):
            print(f"--- step {i} ---")
            print("href    :", s["href"])
            print("dialogs :", len(s["dialogs"]))
            print("ls      :", json.dumps(s["ls"], indent=2))
        final = out[-1]["ls"]
        ok = (final.get("orderly_mainnet_address", "").lower() == a2.lower()
              and len(out[-1]["dialogs"]) == 0)
        # 旧 key 条目应仍保留
        old_kept = f"orderly_mainnet_{a1}".upper() in {k.upper() for k in final}
        print("\n[+] overwrite address:", ok, "| old entry kept:", old_kept)
        return

    out = probe([link1])[0]
    print("href    :", out["href"])
    print("dialogs :", len(out["dialogs"]))
    print("ls      :", json.dumps(out["ls"], indent=2))
    addr_ok = out["ls"].get("orderly_mainnet_address", "").lower() == a1.lower()
    entry = None
    for name, val in out["ls"].items():
        if name.lower() == f"orderly_mainnet_{a1}".lower():
            entry = val
    print("\n[+] address installed:", addr_ok)
    print("[+] key entry:", entry)
    print("[+] dialogs (must be 0):", len(out["dialogs"]))


if __name__ == "__main__":
    main()
