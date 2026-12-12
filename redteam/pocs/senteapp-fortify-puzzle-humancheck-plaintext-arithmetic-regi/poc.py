#!/usr/bin/env python3
# SenteApp (Laravel + Inertia + Fortify) 注册 human-check「puzzle」明文算术自动求解 + 自动建号
# 依赖: pip install requests
# 用法: BASE=https://<TARGET> python3 senteapp_puzzle_register.py

import os, re, sys, secrets, string, json
import requests

BASE = os.environ.get("BASE", "https://<TARGET>")
UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36"

CN = {"零": 0, "〇": 0, "一": 1, "二": 2, "两": 2, "三": 3, "四": 4,
      "五": 5, "六": 6, "七": 7, "八": 8, "九": 9}


def cn2num(s: str) -> int:
    """把 零~九十九 的中文数字转 int；纯数字原样返回。"""
    s = s.strip()
    if s.isdigit():
        return int(s)
    if "十" in s:
        a, _, b = s.partition("十")
        tens = CN.get(a, 1) if a else 1
        ones = CN.get(b, 0) if b else 0
        return tens * 10 + ones
    v = 0
    for ch in s:
        if ch in CN:
            v = v * 10 + CN[ch]
    return v


OPS = [("加上", "+"), ("加", "+"), ("减去", "-"), ("减", "-"),
       ("乘以", "*"), ("乘", "*"), ("除以", "/"), ("除", "/")]


def solve(question: str) -> int:
    """解析「二 加 八 等于几？」一类明文算术题。"""
    q = question.replace("？", "").replace("?", "").split("等于")[0].strip()
    for word, op in OPS:
        if word in q:
            left, _, right = q.partition(word)
            a = cn2num(left.replace(" ", ""))
            b = cn2num(right.replace(" ", ""))
            return {"+": a + b, "-": a - b, "*": a * b, "/": a // b}[op]
    raise ValueError("无法解析的题目: %r" % question)


def rand_username(n=8):
    return "ztg" + "".join(secrets.choice(string.ascii_lowercase + string.digits) for _ in range(n))


def rand_password():
    return "Zt#" + "".join(secrets.choice(string.ascii_letters + string.digits) for _ in range(8))


def main():
    s = requests.Session()
    s.trust_env = False          # 跳过本机代理，避免代理页造成假响应
    s.verify = False
    s.headers.update({"User-Agent": UA})

    # 1) 建会话 + 取 csrf-token
    r = s.get(BASE + "/register", timeout=20)
    print("[1] GET /register ->", r.status_code, len(r.text), "B")
    m = re.search(r'<meta name="csrf-token" content="([^"]+)"', r.text)
    if not m:
        print("[-] 未取到 csrf-token，可能不是 SenteApp 或页面结构已变")
        return 1
    csrf = m.group(1)

    # 2) 取人机校验题目（明文中文算术）
    h = {"X-CSRF-TOKEN": csrf, "Accept": "application/json",
         "X-Requested-With": "XMLHttpRequest", "Content-Length": "0"}
    r = s.post(BASE + "/auth/human-check", headers=h, timeout=20)
    print("[2] POST /auth/human-check ->", r.status_code, r.text[:300])
    data = r.json()
    question, token_id = data.get("question") or data.get("text"), data.get("id")
    ans = solve(question)
    print("    SOLVED", question, "=>", ans)

    # 3) 自动注册
    username = rand_username()
    password = rand_password()
    body = {
        "username": username,
        "password": password,
        "password_confirmation": password,
        "name": username.replace("ztg", "Zt "),
        "workspace": username.replace("ztg", "Zt "),
        "industry": "general",
        "ref": "",
        "locale": "zh-CN",
        "terms": True,
        "terms_version": "2026-09-28",   # 需与目标当前版本串一致
        "plan": "",
        "period": "",
        "human_check_id": token_id,
        "human_check_answer": str(ans),
    }
    r = s.post(BASE + "/register", json=body,
               headers={"X-CSRF-TOKEN": csrf, "Accept": "application/json"}, timeout=25)
    print("[3] POST /register ->", r.status_code, r.text[:400])
    if r.status_code not in (200, 201):
        print("[-] 建号失败，检查 terms_version / 字段名 / 是否 429")
        return 1

    # 4) 直接登录验证会话有效
    r = s.post(BASE + "/login",
               json={"email": username, "password": password, "remember": True},
               headers={"Accept": "application/json"}, timeout=20)
    print("[4] POST /login ->", r.status_code, r.text[:200])

    # 5) 读 Inertia props 确认真实会话（auth.user 非空）
    r = s.get(BASE + "/", headers={"X-Inertia": "true",
                                   "X-Inertia-Version": "", "Accept": "application/json"},
              timeout=20)
    print("[5] GET / (Inertia) ->", r.status_code, r.text[:400])
    print("[*] 账号:", username, "/ 口令:", "<REDACTED>")
    return 0


if __name__ == "__main__":
    sys.exit(main())