# JeecgBoot /sys/thirdLogin/oauth2/{source}/{login|callback} 零凭据可达：provider 白名单 oracle

## 一句话
`/sys/thirdLogin/**` 整段在 Shiro anon 名单内。`oauth2/{source}/login` 与 `/callback` 两叶真实挂载
（不是 `NoHandlerFound`），`{source}` 被解析后进入白名单判别：
不在名单的 source 统一回 `200 / 18B「不支持的<source>」`；
在白名单的 source 进入租户查询分支，回 `200 / 99B {"code":500,"message":"租户不存在！"}`。
⇒ 零凭据即可判定哪些第三方登录 provider 已被配置，且租户校验错误分支匿名可达。

## 前置条件
- 零账号 / 零 Cookie / 零 token。
- 真实 API 前缀从 `/_app.config.js` 的 `VITE_GLOB_API_URL` 取（常见 `/jeecgboot`，nginx 反代到上游 `/jeecg-boot`）。
  猜前缀（如 `/jeecg-boot`）会命中 SPA 兜底 HTML = 假阳性。
- `curl -sk --noproxy '*' --path-as-is`：`--path-as-is` 必带，否则客户端会归一化 URL 段。
- 串行 ≥1.5s。

## 三档基线（缺一不可，否则无法区分"匿名但未注册"与"真端点"）
```bash
H='https://<host>'; P='/jeecgboot'
U='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
C=(--noproxy '*' --path-as-is -sk --max-time 20 -A "$U")

# ① 门基线：全站 Shiro 确实在岗
curl "${C[@]}" "$H$P/sys/user/list?pageSize=1"
#   期望 401 / ≈93B {"success":false,"message":"token为空!","code":401}

# ② NoHandlerFound 基线：未注册叶
curl "${C[@]}" "$H$P/sys/thirdLogin/getLoginUserX/1/1/1"
#   期望 200 / ≈126B {"code":404,"message":"路径不存在，请检查路径是否正确",...}

# ③ 路由健康
curl "${C[@]}" "$H$P/sys/getEncryptedString"
#   期望 200 / ≈124B {"code":0,...}
```

## 主判据（四发定型）
```bash
curl "${C[@]}" "$H$P/sys/thirdLogin/oauth2/github/login?state=<rand>&tenantId=0"     # 200 / 18B 不支持的 github
curl "${C[@]}" "$H$P/sys/thirdLogin/oauth2/qarnd<rand>/login?state=<rand>&tenantId=0" # 200 / 18B 不支持的 qarnd...
curl "${C[@]}" "$H$P/sys/thirdLogin/oauth2/github/callback?state=<rand>&code=<rand>&tenantId=0"  # 200 / 18B
curl "${C[@]}" "$H$P/sys/thirdLogin/oauth2/dingding/login?state=<rand>&tenantId=0"    # 200 / 99B 租户不存在！
```

### 判读
| 响应 | 含义 |
|---|---|
| `200 / 18B「不支持的<source>」` | 叶真挂载、`{source}` 被解析，但该 source 不在白名单 |
| `200 / 99B {"code":500,"message":"租户不存在！"}` | source 在白名单，进入租户查询分支（差异化决定性）|
| `200 / 126B「路径不存在」` | **叶未注册**（NoHandlerFound），与上面两档完全不同 |
| `401 / 93B「token为空!」` | 落到 Shiro 门，说明打错前缀或路径 |

关键点：**随机 source 与已知 source 回同一份 18B 正文** ⇒ 证明是白名单判别，
不是整条路径未注册（归一化后 md5 相同即可坐实）。
已知合法 source 的权威来源：`/v3/api-docs`（本族实例回 506944B）里 `opId=OauthDingDingLogin`
这类独立 operation 就是白名单成员清单 —— 0 发包从文档读出，不靠猜。

## 常见假阴性
- 前缀猜错 → 命中 SPA 兜底 HTML 或 404。
- 少了 `--path-as-is`，客户端把 `{source}` 段归一化。
- 只打 client 端路由（如 `dingtalk` vs `dingding` 拼写差异）就断言"provider 不存在"——两者是否同一 handler 未验证，勿下结论。
- 把 18B 与 126B 混为一谈：一个是白名单拒绝，一个是叶未注册。
- 走 mitm 代理改写响应。

## 影响与边界
已证实：零凭据可判定 provider 白名单成员、租户校验错误分支可匿名读取（含 timestamp）。
未证实（勿夸大）：未取得任何有效第三方 token、未签发/冒用任何登录用户；
只观测到 `tenantId=0` 的「租户不存在！」单一分支，**没有有效 tenantId 做二分对照 ⇒ 不称其为可枚举 oracle**，
只称「错误分支匿名可达」。定 low。

## 修复
把 `/sys/thirdLogin/**` 从 anon 白名单里按需最小化；对租户校验错误统一返回通用文案，不回显「租户不存在」。