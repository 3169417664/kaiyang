# Grafana 本地登录失败保护（锁定/限速）缺失探测

## 0. 指纹与基线

```bash
curl -s --noproxy '*' http://<TARGET>:3000/api/health
# {"commit":"...","database":"ok","version":"13.2.0"}

curl -s -i --noproxy '*' -X POST 'http://<TARGET>:3000/login' \
  -H 'Content-Type: application/json' \
  -H 'X-Forwarded-For: 198.51.100.11' \
  -H 'X-Real-IP: 198.51.100.11' \
  -d '{"user":"admin","password":"Wr0ngPass!x"}'
```

失败基线（Grafana 13.2.0 实测）：

```
HTTP/1.1 401 Unauthorized
Content-Type: application/json

{"statusCode":401,"messageId":"password-auth.failed","message":"Invalid username or password"}
```

注意：Grafana 对「用户不存在」与「口令错误」返回完全相同的 401/messageId，
因此该接口**不能**用来做用户名存在性枚举。

## 1. 探测脚本

```python
#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Grafana 登录失败保护（锁定/限速/退避）缺失探测
用法:
  python grafana_login_no_lockout_probe.py --base http://TARGET:3000 --user admin --n 8
  python grafana_login_no_lockout_probe.py --base http://TARGET:3000 --user admin --n 8 --rotate-xff
"""
import argparse
import time

import requests
import urllib3

urllib3.disable_warnings()

XFF_POOL = ["198.51.100.11", "203.0.113.22", "192.0.2.33", None]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--base", required=True, help="http://host:3000")
    ap.add_argument("--user", default="admin")
    ap.add_argument("--password", default="Wr0ngPass!x", help="必须是错误口令，绝不能是疑似正确口令")
    ap.add_argument("--n", type=int, default=8)
    ap.add_argument("--interval", type=float, default=3.3)
    ap.add_argument("--xff", default="198.51.100.11")
    ap.add_argument("--rotate-xff", action="store_true")
    a = ap.parse_args()

    s = requests.Session()
    s.trust_env = False      # 关键：绕过本机 TUN/全局代理，否则 XFF 会被代理改写
    s.verify = False

    url = a.base.rstrip("/") + "/login"
    for i in range(a.n):
        xff = XFF_POOL[i % len(XFF_POOL)] if a.rotate_xff else a.xff
        h = {"Content-Type": "application/json", "User-Agent": "Mozilla/5.0"}
        if xff:
            h["X-Forwarded-For"] = xff
            h["X-Real-IP"] = xff
        t0 = time.time()
        r = s.post(url, json={"user": a.user, "password": a.password},
                   headers=h, timeout=15, allow_redirects=False)
        dt = time.time() - t0
        print("[%02d] xff=%-15s HTTP %s %.2fs retry-after=%s body=%s"
              % (i + 1, xff or "None", r.status_code, dt,
                 r.headers.get("Retry-After"), r.text.strip()[:200]))
        time.sleep(a.interval)


if __name__ == "__main__":
    main()
```

## 2. 实测输出（Grafana 13.2.0，固定伪造来源）

```
[01] xff=198.51.100.11 HTTP 401 0.61s retry-after=None body={"statusCode":401,"messageId":"password-auth.failed","message":"Invalid username or password"}
[02] xff=198.51.100.11 HTTP 401 0.42s retry-after=None
[03] xff=198.51.100.11 HTTP 401 0.40s retry-after=None
[04] xff=198.51.100.11 HTTP 401 0.34s retry-after=None
[05] xff=198.51.100.11 HTTP 401 0.33s retry-after=None
[06] xff=198.51.100.11 HTTP 401 0.25s retry-after=None
[07] xff=203.0.113.22   HTTP 401 0.25s retry-after=None
[08] xff=192.0.2.33     HTTP 401 0.25s retry-after=None
[09] xff=198.51.100.11  HTTP 401 0.25s retry-after=None
[10] xff=None           HTTP 401 0.26s retry-after=None
```

## 3. 判读

| 现象 | 结论 |
|---|---|
| 第 6 发（已超默认 5 次/5 分钟）仍 401，无 429、无 Retry-After | 失败计数/锁定未生效 |
| 响应耗时随失败次数递减（0.61s→0.25s） | 没有失败退避（没有 sleep/惩罚延迟） |
| 换 XFF / 去掉 XFF 后回包逐字节同形、耗时不变 | **不存在按 XFF 分桶的计数器**；XFF 轮换既不能"重置"也不构成"绕过" |
| 出现 429 / Retry-After / 明确 too-many 文案 / 耗时递增 | 保护生效，该路线不通，停止烧号 |
| 200/302 + Set-Cookie: grafana_session=... + {"message":"Logged in"} | 口令命中；必须带 cookie 复访 GET /api/user 确认身份 |

参考基线：Grafana 原生 brute force protection 按「用户名 + 客户端 IP」计数，
默认 5 次/5 分钟；可被配置关闭（disable_brute_force_login_protection=true），
也可因反代/容器重启/多副本各自计数而整体失效。因此**必须实测**，不能靠版本号推断。

## 4. 边界

- 本方法只证明「失败保护缺失」这一爆破面，不证明账号存在、也不产出会话。
- Grafana 对不存在用户返回同一 messageId，故不得据此声称枚举出 admin。
- 若 429 来自前置 nginx/WAF，需看响应体与 Server 头区分，别错记成 Grafana 行为。
- 授权范围内做有界验证即可（本例 10 发），不要拿大字典真跑。