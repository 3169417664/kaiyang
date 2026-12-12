# 登录 username 含 NUL 字节 → 稳定 500：一个判定「参数进入 DB 查询层」的差分探针

## 一句话

把 `\u0000` 只放进 `username`，接口从 401 变成通用 500；放进 password 或其它字段仍是 401。
这个分叉说明 username 被直接送进用户查询逻辑，且 0x00 未在入口过滤、底层异常未被捕获。

## 实测样本（app-data 日志采集后台）

```
POST /admin/auth/login HTTP/2
Host: <HOST>
Content-Type: application/json
Content-Length: ...

{"username":"admin\u0000","password":"<任意错误口令>"}
```

```
HTTP/2 500
content-type: application/json; charset=utf-8
content-length: 26

{"error":"internal error"}
```

- 5 次重复采样全部 500（199–205ms）
- 无堆栈、无 SQL/驱动报错、无任何数据回显
- `server: nginx/1.27.5`

## 对照组（真正的判据在这里）

| 请求体 | 期望 | 实测 | 说明 |
|---|---|---|---|
| `{"username":"admin\u0000","password":"<错误口令>"}` | 500 | 500 / 26B `internal error` | 主信号 |
| `{"username":"admin","password":"<错误口令>\u0000"}` | 401 | 401 / 31B `invalid credentials` | 口令分支正常 → 异常只出在 username 查询路径 |
| 再加一个字段 `"app":"x\u0000y"` | 401 | 401 | 非 username 字段不参与该查询 |
| JSON 末尾多一个 `\u0000` | 401 | 401 | 排除 JSON 解析器整体崩溃 |
| `{"username":"<不存在的账号>\u0000",...}` | 500 | 500 | 排除「账号存在性」造成异常 |
| `"\u0000"` / `"\u0000admin"` / 双 NUL / 32×NUL | 500 | 全 500 | 强信号，非单点偶然 |

只有「username 含 NUL → 500；password 含 NUL → 401」两者同时成立，才能把异常钉在 username 的 DB 查询路径上。

## 为什么值得记

1. 它是零成本、只读的**层级指纹**：证明该参数确实进了数据库访问层，为后续判断「注入面在哪」提供定位依据。
2. 它同时是一条**负面判据**：500 无堆栈、无回显、无数据分叉 ⇒ 不能报 SQL 注入、不能报信息泄露。
   这类接口最常见被误报，本条明确写死边界：severity=low，类别是健壮性/错误处理缺陷。
3. 若同一实现的另一个登录/查询接口对 NUL 仍返回 401，说明过滤器只覆盖了一部分入口，可用来找「漏挂校验」的兄弟接口。

## 复现脚本

```python
import requests

URL = "https://<HOST>/admin/auth/login"
BAD = "<任意错误口令>"

def probe(body):
    r = requests.post(URL, json=body, timeout=15, verify=False)
    return r.status_code, len(r.content), r.text[:120]

cases = {
    "username_nul":  {"username": "admin\x00", "password": BAD},
    "password_nul":  {"username": "admin", "password": BAD + "\x00"},
    "unknown_nul":   {"username": "zzq9nx_doesnotexist\x00", "password": "x"},
    "baseline_401":  {"username": "admin", "password": BAD},
}
for k, b in cases.items():
    print(k, probe(b))
```

> 注意：`requests` 默认读环境代理（本类目标曾因代理返回 502/改写体造成假阴性），必要时
> `session.trust_env = False`；curl 用 `--noproxy '*'`。

## 判读矩阵

| 观察 | 结论 |
|---|---|
| username+0x00 → 500 通用错误；password+0x00 → 401 | username 进 DB 查询层，0x00 未过滤，异常未捕获（本例） |
| username+0x00 → 401 | 入口已做字符集校验，探针无信号，不必继续 |
| 500 且回显堆栈/驱动错误/表名 | 升级跟进：信息泄露 → 注入方向 |
| 500 仅在「账号存在」时出现 | 那是逻辑差异，不是 NUL 解析问题，重新设计对照 |
| 500 但 body 为空且连接被重置 | 先怀疑代理/WAF，换出口复测再下结论 |

## 修复建议

- 入口对 username 做白名单/字符集校验（拒绝 0x00 及控制字符），返回 400 而不是让异常冒泡
- DB 查询层的 error 统一兜底成 500 通用体（本例已做，这点是好的），但不应让非法输入走到查询层
- 不能据此认为「安全」：错误处理做得好 ≠ 参数化查询到位，需另行验证