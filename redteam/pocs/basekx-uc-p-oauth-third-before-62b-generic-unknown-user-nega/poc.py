# basekx /uc/p/oauth/third/before 复核（阴性订正）

## 结论
- 端点匿名可达、form-urlencoded、无频控/无锁定，但 **62B 是通用未知用户失败，不是凭据校验分支**。
- 判据：`缺 password` / `password=` / 5000 字口令 与 随机不存在用户名+错口令 全部返回同一
  `200 / 62B / sha256 前12 = db1560eab926 {"code":-1,"msg":"Incorrect username or password","data":null}`。
  响应在口令处理之前发出。

## 矩阵（2026-11-18，匿名，串行）
| 请求体 | 响应 |
|---|---|
| 随机不存在邮箱+错口令 | 200 62B db1560eab926 |
| 缺 username | 200 48B invalid_username |
| JSON 体 | 200 48B invalid_username |
| username= 空值 | 200 62B（**不是** 54B Interval Service Error） |
| 缺 password / 空 password / 5000 字 | 200 62B db1560eab926 |
| telCountryCode=空/abc/999999、HPP、手机号格式、大写、abc/500字/空格 username | 全部 200 62B |
| 完全不带 platform/version/tenantId/lang | 200 62B（四头非必需） |
| GET | 405 |

## 限速
- 同一用户 30 次错口令（1.05s 间隔）：30/30 200/62B，`X-Ratelimit-Remaining` 恒 9999，无 429/锁定/延时递增。
- 3 用户 ×3：9/9 同；3 线程 ×3 并发：9/9 同（Remaining 瞬时 9999→9997 后回 9999）。

## 未决 / 证伪条件
- 现有账号 + 正确 RSA 口令是否返回非 62B（uuid/isThirdLogin/票据）未验证——需自控已注册账号，本意图禁用。
- 若出现该分叉，则「存在账号时确有凭据校验」成立，需另立意图授权复测。

## 复现脚本
/opt/artex/data/tasks/15/i6027/{p0_shape.py,p1_ratelimit.py,p2_variants_conc.py,p3_format.py}
（注意：本机直连 443 Network unreachable，需走平台记录代理，requests trust_env=True）