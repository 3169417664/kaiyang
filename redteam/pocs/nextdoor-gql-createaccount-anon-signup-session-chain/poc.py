# Nextdoor 匿名建号 → password grant → /session/ 落地 Cookie
# 五步链路：login csrftoken → gql createAccount → auth/v2/token → /session/ → me 验证
# 用法：python nextdoor_createaccount_chain.py --email <唯一邮箱> --password <口令>
#      python nextdoor_createaccount_chain.py --emails emails.txt --delay 4

import argparse
import json
import random
import string
import sys
import time

import requests

BASE = "https://nextdoor.com"
AUTH = "https://auth.nextdoor.com"
CLIENT_ID = "NEXTDOOR-WEB"
UA = ("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
      "(KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36")

CREATE_ACCOUNT_MUTATION = """
mutation C($input: CreateAccountInput!) {
  createAccount(input: $input) {
    __typename
    ... on CreateAccountPayload { userProfileId }
    ... on SchematizedError { errorName message errorCode }
  }
}
"""


def new_session():
    s = requests.Session()
    s.trust_env = False          # 有 TUN / 全局代理时必开，否则 Set-Cookie 可能来自假出口
    s.headers.update({
        "User-Agent": UA,
        "Accept-Language": "en-US,en;q=0.9",
        "Origin": BASE,
        "Referer": BASE + "/login/",
    })
    return s


def log(step, msg):
    print(f"[{step}] {msg}", flush=True)


def step1_csrf(s):
    r = s.get(BASE + "/login/", timeout=20)
    csrf = s.cookies.get("csrftoken")
    log("1", f"GET /login/ -> {r.status_code}, csrftoken={'yes' if csrf else 'MISSING'}")
    if r.status_code != 200 or not csrf:
        raise RuntimeError("未拿到 csrftoken")
    return csrf


def step2_create(s, csrf, email, password, first, last):
    body = {
        "query": CREATE_ACCOUNT_MUTATION,
        "variables": {"input": {
            "profile": {"firstName": first, "lastName": last},
            "nextdoorAccount": {"email": email, "password": password},
        }},
    }
    r = s.post(BASE + "/api/gql/", json=body, timeout=20, headers={
        "x-csrftoken": csrf,
        "X-CSRFToken": csrf,
        "Content-Type": "application/json",
    })
    try:
        data = r.json()
    except Exception:
        raise RuntimeError(f"createAccount 非 JSON: {r.status_code} {r.text[:300]}")
    node = (data.get("data") or {}).get("createAccount") or {}
    log("2", f"POST /api/gql/ -> {r.status_code} {json.dumps(node, ensure_ascii=False)}")
    if node.get("__typename") != "CreateAccountPayload" or not node.get("userProfileId"):
        raise RuntimeError(
            "建号失败：期望 CreateAccountPayload+userProfileId。"
            "1006=请求体字段结构不符；1001/34/35 多为风控或邀请码门禁"
        )
    return node["userProfileId"]


def step3_token(email, password):
    r = requests.post(AUTH + "/v2/token", timeout=20, data={
        "grant_type": "password",
        "client_id": CLIENT_ID,
        "username": email,
        "password": password,
        "scope": "openid email",
    }, headers={"User-Agent": UA})
    try:
        data = r.json()
    except Exception:
        raise RuntimeError(f"token 非 JSON: {r.status_code} {r.text[:300]}")
    log("3", f"POST auth/v2/token -> {r.status_code} "
             f"access_token={'yes' if data.get('access_token') else 'no'} "
             f"expires_in={data.get('expires_in')}")
    if r.status_code != 200 or not data.get("access_token") or not data.get("id_token"):
        raise RuntimeError(f"password grant 失败：{data} "
                           "（400 invalid_grant=账号已存在/口令不符/建号未落库）")
    return data


def step4_session(s, csrf, tok):
    r = s.post(BASE + "/session/", timeout=20, headers={
        "Content-Type": "application/vnd.nextdoor/schema/session-request.v1+json",
        "X-CSRFToken": csrf,
        "x-csrftoken": csrf,
    }, data=json.dumps({
        "session_type": "cookie",
        "access_token": tok["access_token"],
        "id_token": tok["id_token"],
    }))
    cookies = {k: ("%.12s..." % v) for k, v in s.cookies.get_dict().items()}
    log("4", f"POST /session/ -> {r.status_code}, cookies={list(cookies)}")
    if r.status_code != 204:
        raise RuntimeError(f"/session/ 期望 204，实际 {r.status_code}: {r.text[:200]}")
    for name in ("ndbr_at", "ndbr_idt"):
        if not s.cookies.get(name):
            raise RuntimeError(f"/session/ 未下发 {name} Cookie，登录态未建立")
    return True


def step5_me(s, csrf, expect_id, expect_email):
    q = "{me{user{id legacyUserId secureUserId email}}}"
    r = s.get(BASE + "/api/gql/", timeout=20,
              params={"query": q}, headers={"X-CSRFToken": csrf, "x-csrftoken": csrf})
    try:
        data = r.json()
    except Exception:
        raise RuntimeError(f"me 非 JSON: {r.status_code} {r.text[:300]}")
    user = ((data.get("data") or {}).get("me") or {}).get("user") or {}
    log("5", f"GET /api/gql/ me -> {r.status_code} {json.dumps(user, ensure_ascii=False)}")
    if not user:
        raise RuntimeError("me 为空：会话未生效（检查 Cookie 域是否为 .nextdoor.com、三个 Cookie 是否齐全）")
    if expect_id and user.get("id") != expect_id:
        raise RuntimeError(f"身份不符：期望 {expect_id}，实际 {user.get('id')}")
    if expect_email and (user.get("email") or "").lower() != expect_email.lower():
        raise RuntimeError("邮箱不符，可能用了旧会话 Cookie")
    return user


def run_one(email, password, first, last, keep_going):
    s = new_session()
    result = {"email": email, "ok": False}
    try:
        csrf = step1_csrf(s)
        uid = step2_create(s, csrf, email, password, first, last)
        result["userProfileId"] = uid
        tok = step3_token(email, password)
        step4_session(s, csrf, tok)
        user = step5_me(s, csrf, uid, email)
        result["user"] = user
        result["ok"] = True
    except Exception as e:
        result["error"] = str(e)
        log("!", f"{email}: {e}")
        if not keep_going:
            raise
    return result


def gen_password(n=12):
    alphabet = string.ascii_letters + string.digits + "!@#$%"
    return "".join(random.choice(alphabet) for _ in range(n))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--email")
    ap.add_argument("--password")
    ap.add_argument("--emails", help="逐行 email 或 email:password")
    ap.add_argument("--first", default="Casey")
    ap.add_argument("--last", default="Probe")
    ap.add_argument("--delay", type=float, default=4.0, help="每个账号间隔秒")
    ap.add_argument("--keep-going", action="store_true")
    ap.add_argument("--out", default="session_artifacts.json")
    args = ap.parse_args()

    jobs = []
    if args.emails:
        with open(args.emails, encoding="utf-8") as f:
            for line in f:
                line = line.strip()
                if not line or line.startswith("#"):
                    continue
                if ":" in line:
                    e, p = line.split(":", 1)
                else:
                    e, p = line, args.password or gen_password()
                jobs.append((e, p))
    elif args.email:
        jobs.append((args.email, args.password or gen_password()))
    else:
        ap.error("需要 --email 或 --emails")

    results = []
    for i, (email, password) in enumerate(jobs):
        if i:
            time.sleep(args.delay)
        results.append(run_one(email, password, args.first, args.last, args.keep_going))

    with open(args.out, "w", encoding="utf-8") as f:
        json.dump(results, f, ensure_ascii=False, indent=2)
    ok = sum(1 for r in results if r["ok"])
    print(f"\n完成 {ok}/{len(results)}，明细见 {args.out}")
    sys.exit(0 if ok == len(results) else 1)


if __name__ == "__main__":
    main()