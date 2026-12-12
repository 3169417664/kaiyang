#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Spring Boot 支付网关 —— 基于 OpenAPI 的 path x method 鉴权覆盖矩阵匿名探测
（复用于 finding_id=317 / payment.germaniasport.hr 那套 springdoc + Spring Security Basic 网关）

用法:
  python3 payment_gw_matrix_unauth.py https://payment.example.hr --origin 203.0.113.10
  python3 payment_gw_matrix_unauth.py https://payment.example.hr --origin 203.0.113.10 \
        --methods GET,POST,PUT --sleep 3 --limit 50 --out matrix.json

设计要点:
  1. 只发空体 {} / 无 body，只读探测，不构造任何资金参数；
  2. 三分类判据: 401/403 = 受保护 | 404+基线长度 = 未映射 | 其余 = 已进业务层(未授权可达)；
  3. 必须带 --resolve 钉源站 IP + --noproxy '*'，否则 CDN/WAF 会给出假 403；
  4. 自动做对照: /hdapp/<uuid> 应 401，随机路径应 404；
  5. 每请求 sleep ，默认 3s，避免风控与误伤。
"""
import argparse
import json
import os
import re
import subprocess
import sys
import time

BODY_METHODS = {"POST", "PUT", "PATCH"}
SKIP_METHODS = {"OPTIONS", "HEAD", "TRACE", "CONNECT"}
UUID_ZERO = "00000000-0000-0000-0000-000000000000"
RANDOM_BASELINE = "/zzq9f3a2c-nonexist-8092"


def curl(host, origin, method="GET", path="/", body=None, extra=None, timeout=25):
    args = ["curl", "-sk", "--noproxy", "*", "-m", str(timeout),
            "-X", method]
    if origin:
        args += ["--resolve", "%s:443:%s" % (host, origin)]
    if body is not None:
        args += ["-H", "Content-Type: application/json", "--data-binary", body]
    if extra:
        args += extra
    args += ["-w", "\n__META__%{http_code} %{size_download}",
             "https://%s%s" % (host, path)]
    p = subprocess.run(args, capture_output=True, text=True)
    out = p.stdout
    code, size = 0, 0
    m = re.search(r"__META__(\d+) (\d+)\s*$", out)
    if m:
        code, size = int(m.group(1)), int(m.group(2))
        out = out[:m.start()]
    return code, size, out


def parse_openapi(text):
    """优先 pyyaml；没有就用正则抠 paths -> methods 的最小解析。"""
    try:
        import yaml  # noqa
        doc = yaml.safe_load(text)
        out = []
        for path, item in (doc.get("paths") or {}).items():
            if not isinstance(item, dict):
                continue
            for k in item:
                if k.lower() in ("get", "post", "put", "delete", "patch", "head", "options"):
                    out.append((path, k.upper()))
        return out
    except Exception:
        pass
    out, cur = [], None
    for line in text.splitlines():
        m = re.match(r"^\s{2}(/\S+):\s*$", line)
        if m:
            cur = m.group(1)
            continue
        m = re.match(r"^\s{4}(get|post|put|delete|patch|head|options):\s*$", line)
        if m and cur:
            out.append((cur, m.group(1).upper()))
    return out


def concrete(path):
    """把 {var} 换成固定不存在的占位值，避免随机值触发不同校验分支。"""
    return re.sub(r"\{[^}]+\}", "ARTEX-NONEXIST-8092", path)


def classify(code, size, body, baseline_size):
    if code in (401, 403):
        return "PROTECTED"
    if code == 404 and abs(size - baseline_size) <= 64:
        return "NOT_MAPPED"
    if code == 405:
        return "METHOD_NOT_ALLOWED"
    if 200 <= code < 300:
        return "UNAUTH-2XX"
    if code in (400, 406, 409, 415, 422, 500, 502, 503):
        return "UNAUTH-BIZ"
    return "OTHER"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("base", help="https://<payment-host>")
    ap.add_argument("--origin", default="", help="源站 IP（绕 CDN 必填）")
    ap.add_argument("--docs", default="/v3/api-docs.yaml", help="OpenAPI 路径")
    ap.add_argument("--methods", default="", help="只测这些方法, 如 GET,POST")
    ap.add_argument("--limit", type=int, default=0)
    ap.add_argument("--sleep", type=float, default=3.0)
    ap.add_argument("--out", default="")
    a = ap.parse_args()

    host = a.base.split("://", 1)[-1].strip("/")
    only = [x.strip().upper() for x in a.methods.split(",") if x.strip()]

    print("[*] target=%s origin=%s" % (host, a.origin or "(via CDN)"))
    code, size, body = curl(host, a.origin, "GET", a.docs)
    print("[*] %s -> %s %sB" % (a.docs, code, size))
    if code != 200 or not body.strip():
        print("[!] 拿不到 OpenAPI，改用 OPTIONS 探测路径存在性；结论强度下降")
        sys.exit(2)
    pairs = parse_openapi(body)
    print("[*] OpenAPI 解析出 %d 个 path x method" % len(pairs))
    if only:
        pairs = [(p, m) for (p, m) in pairs if m in only]
    if a.limit:
        pairs = pairs[:a.limit]

    # 基线
    b_code, b_size, _ = curl(host, a.origin, "GET", RANDOM_BASELINE)
    print("[*] 阴性基线 %s -> %s %sB" % (RANDOM_BASELINE, b_code, b_size))

    rows, n_unauth = [], 0
    for path, method in pairs:
        time.sleep(a.sleep)
        send_body = "{}" if method in BODY_METHODS else None
        c, s, b = curl(host, a.origin, method, concrete(path), send_body)
        verdict = classify(c, s, b, b_size)
        if verdict.startswith("UNAUTH"):
            n_unauth += 1
        snippet = " ".join(b.split())[:120]
        rows.append({"path": path, "method": method, "code": c,
                     "size": s, "verdict": verdict, "snippet": snippet})
        print("%-7s %-55s %3s %6sB  %-16s %s"
              % (method, path, c, s, verdict, snippet))

    # 对照组（结论成立的必要条件）
    time.sleep(a.sleep)
    hc, hs, _ = curl(host, a.origin, "GET", "/hdapp/" + UUID_ZERO)
    print("\n[*] 对照 /hdapp/{uuid} GET -> %s %sB (期望 401=鉴权链存在)" % (hc, hs))

    protected = [r for r in rows if r["verdict"] == "PROTECTED"]
    print("[=] 受保护 %d / 匿名可达 %d / 未映射 %d / 其它 %d"
          % (len(protected), n_unauth,
             sum(1 for r in rows if r["verdict"] == "NOT_MAPPED"),
             sum(1 for r in rows if r["verdict"] in ("OTHER", "METHOD_NOT_ALLOWED"))))
    if hc in (401, 403) and n_unauth:
        print("[+] 判定成立: 应用内有 Basic 鉴权链(%d)但 %d 个 path x method 未覆盖" % (hc, n_unauth))
    elif hc in (200, 204):
        print("[!] 对照也通: 可能是整站无鉴权，属另一类问题，请另立条目")
    else:
        print("[-] 对照不通: 检查 --resolve/--noproxy/SNI 是否生效")

    if a.out:
        with open(a.out, "w") as f:
            json.dump({"host": host, "matrix": rows}, f, ensure_ascii=False, indent=1)
        print("[*] 已写 %s" % os.path.abspath(a.out))


if __name__ == "__main__":
    main()


# ─────────────────────────────────────────────────────────────────────────
# 该实例（payment.germaniasport.hr，源站 91.213.84.21）实测到的 36 个方法里
# 只有 2 个受保护，其余 34 个为匿名可达，重点处理器如下（空体即可判定）：
#
#   受保护(401 + WWW-Authenticate: Basic realm="Realm"):  GET /hdapp/{uuid}, PUT /hdapp/{uuid}
#
#   500 "CharSequence cannot be null or empty." (已进业务层):
#     POST /corvus/deposit
#     POST /corvus/deposit-apple-pay
#     POST /corvus-frame/confirm
#     POST /corvus-frame/init-payment
#     POST /corvus-frame/init-payment-with-token
#     POST /corvus-frame/prepare-saved-card
#     POST /skrill/deposit | /skrill/withdrawal | /skrill/withdrawal-with-verification
#     POST /v2/skrill/deposit
#     POST /mobile-agent/deposit | /mobile-agent/withdrawal
#     POST /ipg/deposit
#     POST /deposit-info/first-deposit
#     POST /zabah2h/withdraw
#     POST /aircash/payout
#   500 "Status ne moze biti ...":  POST /skrill-response
#   415 HttpMediaTypeNotSupportedException: POST /ipg/notification-request (发 JSON 时)
#
#   2xx 且结构化业务响应:
#     POST /hdapp {}                              -> {"status":"MALFORMED_REQUIRED_PARAMETERS"}
#     POST /aircash/payin/CreateAndConfirmPayment -> {"Success":false,...,"ErrorMessage":"NO_PARAMETERS"}
#     POST /aircash/payin/CheckPlayer             -> {"IsPlayer":false,...}
#
#   匿名读交易 + 持卡人字段模型 (200, ~534B, 不存在的单号也 200 且字段全 null):
#     GET /corvus/status/{orderNumber}
#     GET /corvus/status-applepay/{orderNumber}
#
#   提现审批面 (400 业务参数校验, 未认证):
#     GET /zabah2h/withdraw/approve ->
#       {"status":"MISSING_REQUIRED_PARAMETERS","message":"Nedostaju parametri za odobrenje isplate","transactionId":null}
#
#   只读配置 / 健康:
#     GET /withdrawal-tax -> {"taxList":[]}
#     GET /transaction-cost -> 交易成本配置
#     GET /health-check/health-check -> {"status":"OK"}
#
#   内部信息泄露:
#     GET /zabah2h/connectivity-test -> 500, exception 透出上游 payment.zabah2h 异常类名
#       与 error_code/error_message 错误体
#
#   阴性基线: GET /zzq9f3a2c-nonexist-8092 -> 404 248B application/json
# ─────────────────────────────────────────────────────────────────────────