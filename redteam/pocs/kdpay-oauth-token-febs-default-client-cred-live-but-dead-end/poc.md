# KDpay / FEBS-Cloud 信封网关 `/<10位NS>/oauth/token`：默认 OAuth 客户端凭据 `febs:123456` 验活，但利用上限为 0

> 与 kb#39687（同网关 `/register/send/emailCode` 匿名发码）、kb#39555（该网关不认 HDPay H5 的 `encrypt-key` 信封）是同一族目标的**不同结论面**。
> 信封构造与现成客户端见 kb#39687 / kb#39654；PEM 取法见 kb#39508。

## 1. 结论（一句话）

`febs:123456`（`Authorization: Basic ZmViczoxMjM0NTY=`，FEBS-Cloud 开源项目自带默认客户端）在 KDpay 网关 `/AnMjSjfe87/oauth/token` 的 **Spring Security OAuth2 客户端认证过滤层被真实接受**——与已知在册客户端 `app:123456` 响应逐字节相同，随机 Basic 被 401 拒绝。
但**只走到 handler 就死了**：没有任何可用的 grant 能换出 access_token，actuator 与 `/auth/user` 上该凭据与随机口令无差别被拒。因此它是「默认弱凭据确实在册」的证据，不是一条可利用的认证绕过。

→ 定级 **low**，报告口径应写「硬编码默认 OAuth 客户端凭据在生产网关验活（配置卫生问题）」，
**不要**写成「OAuth2 认证绕过 / 未授权取 token」。

## 2. 为什么这个判定可信：三分对照

| # | 请求 | 响应 | 说明 |
|---|---|---|---|
| 0 | `GET /AnMjSjfe87/policy/getVersion` | `200 / 376B` `{"code":200,"data":{"versionNumber":"1.0.103"...}}` | 网关可达，未被限流/封禁 |
| 1 | 信封 POST `/AnMjSjfe87/oauth/token`，`Basic ZmViczoxMjM0NTY=`（febs:123456），`grant_type=client_credentials` | `500 / 64B`，解密 `{"code":500,"message":"认证失败"}`，**md5=3728bcd8…** | 已穿过过滤层，进入 token handler |
| 2 | 同上，`Basic YXBwOjEyMzQ1Ng==`（app:123456，已知在册） | `500 / 64B`，**同一 md5=3728bcd8…** | febs 与在册客户端走**同一分支** |
| 3 | 同上，`Basic enp6Onp6eg==`（zzz:zzz）/ `YXJ0ZXg6YXJ0ZXg=`（artex:artex） | `401 / 0B` + `WWW-Authenticate: Basic realm="oauth2/client", Basic realm="Realm"` | 过滤层**确实校验**凭据 |

三条同时成立 = 「febs:123456 是活的、在册的客户端凭据」。
若只有 #1 而 #3 也是 500，说明过滤层只校验口令、不看用户名 → **结论要改判**（见 §6）。

## 3. 前置条件

| 项 | 要求 |
|---|---|
| 目标 | 网关可达；本例 `191.223.209.47:80` 与镜像 `8.210.9.216:80` 行为一致 |
| 命名空间 | 外层路径首段是 10 位随机串（本例 `/AnMjSjfe87`），从 APK outer path / 前端 bundle / 客服 iframe 取，**不要猜** |
| 信封能力 | `encrypt_version: 1.0`、`encrypt_router: <NS>`、`encrypt_p: base64(RSA-1024 PKCS1v1.5 117B 分块(urlencode_plus(aesKey16+iv16)))`、body `base64(AES-128-CBC/PKCS7(内层JSON))` |
| 密钥材料 | 官方 APK `assets/flutter_assets/assets/encrypt/api_public.pem`（造信封）+ `api_private.pem`（解响应）；公开分发文件，非凭据 |
| 凭据 | 无。`febs:123456` 本身来自 FEBS-Cloud 开源默认值与公开 bundle，不是窃取的用户口令 |
| 网络 | 有 TUN/系统代理必须 `curl --noproxy '*'` 或 `requests trust_env=False`，否则代理挑战页会造假 200/假 401 |

## 4. 复现

```bash
export PATH_ENV=AnMjSjfe87            # 换实例时改这里
# 0) 基线
curl -s --noproxy '*' -A 'Mozilla/5.0' \
  "http://<HOST>/$PATH_ENV/policy/getVersion"

# 1~3) 三分对照：用信封客户端（见 kb#39654 / kb#39687）发同一个请求，
#      只改 Authorization，记录 HTTP 码 / 字节数 / 解密后 body / md5。
#   信封内层明文（注意 grand_type 放在 params 里）：
#     {"method":"POST","path":"/AnMjSjfe87/oauth/token",
#      "params":{"grant_type":"client_credentials"},"uid":""}
#   外层头：
#     encrypt_version: 1.0
#     encrypt_router: AnMjSjfe87
#     encrypt_p: <RSA(...)>
#     Authorization: Basic ZmViczoxMjM0NTY=      # febs:123456
#                    Basic YXBwOjEyMzQ1Ng==      # app:123456  ← 在册对照
#                    Basic enp6Onp6eg==          # zzz:zzz     ← 随机对照
#   响应体用 api_private.pem 解 encrypt_res_p → JSON
```

判据（任一不满足即结论不成立）：
1. 步骤 0 为 200 且含 `versionNumber`；
2. `febs` 与 `app` 的响应 **md5 完全相同**（本例 `3728bcd88b0c371438ecd7739c08b8a4`）；
3. `zzz` / `artex` 为 `401 + WWW-Authenticate: Basic realm="oauth2/client"`。

## 5. 利用上限（实测全部撞墙，别再重复烧时间）

| 尝试 | 结果 |
|---|---|
| `grant_type=client_credentials`（febs 与 app 同） | `{"code":500,"message":"认证失败"}` —— 该 grant **未实现**，凭据在册但换不出 token |
| `grant_type=password` `username=febs` | `500/88B` `{"code":500,"message":"请使用手机号登陆"}` —— 只收手机号账户 |
| `grant_type=password` `username=13900000000` + 错口令 | `500/88B` 「用户名或密码错误」，无 token |
| 信封内 `/wallet/actuator/health`、`/actuator/env`、`/actuator/mappings`、`/actuator/gateway/routes`、`/<NS>/actuator/health`、`/MaILucV5CZ/actuator/mappings` 带 febs Basic | 全部 `401/0B` `WWW-Authenticate: Basic realm="Realm"`，与 app / zzz 对照**逐字节相同**（md5=`d41d8cd9…`，即空 body） |
| `GET /auth/user -u febs:123456` | `401/0B`，与 zzz 对照相同 |

> 结论：该凭据只被 **OAuth2 client 过滤层**认，不是 Spring Security actuator 用户；管理面零增量。

## 6. 失败时的常见原因 / 结论修正条件

| 现象 | 原因 |
|---|---|
| `500/43B {"message":"未找到该资源"}` | 命名空间错或该实例不同族（见 kb#39624 的判别法） |
| `426 Please upgrade to encrypted requests` | 信封头缺失，或误用 HDPay H5 的 `encrypt-key` + AES-256-ECB（本网关不认，见 kb#39555） |
| 解密乱码 | 漏 `urldecode`（服务端把 `+` 当空格） |
| `febs` 回 500 但 `zzz` **也**回 500 | 过滤层只校验口令 `123456`，不看用户名 → 「凭据在册」不成立，降级为「默认口令被接受」 |
| `/oauth/check_token` 等其它端点凭该 client 换到 token | 定性升格：需按新证据重写，本条不再是 low |
| 429「访问频率超限」 | 本族 WAF 会升级为硬封 —— 停手冷却，不要用变体刷 |

## 7. 取证与产物

`/opt/artex/data/tasks/41/i19077/{oauth_results.jsonl, act_results.jsonl, env2.py, oauth_probe.py, oauth3.py, act_probe.py}`；2026-11-19 14:36–14:41 (UTC+8)。