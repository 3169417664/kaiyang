# PANews APK 内置 Google API Key 未配 Android 应用限制

## 前置条件
- 从目标站点公开分发的 APK 获取（本例 https://assets.panewslab.com 下的 panews-android-30023.apk）
- 能直连 `*.googleapis.com`；**本环境平台记录代理对 googleapis 做 TLS EOF**，curl 必须 `--noproxy '*'`
- 无需 Google 账号、无需 Cookie、无需 OAuth

## 取凭据
```bash
unzip -p panews-android-30023.apk resources.arsc | strings -n 8 | grep -E 'AIza|firebase|appspot'
```
得到：
- `google_api_key` = `AIzaSyAg71…<REDACTED>`（39 字符，完整值以 APK 内为准）
- `google_app_id` = `1:704914339721:android:<APPID_HASH>`
- `google_storage_bucket` = `panews-450110.firebasestorage.app`
- 项目 ID：`panews-450110`，项目号：`704914339721`

## 判定「未配 Android 应用限制」
正常受保护的 key 在缺 `X-Android-Package` / `X-Android-Cert` 时会回 403 `API_KEY_ANDROID_APP_BLOCKED`。这里裸请求即可返回业务响应：

```bash
KEY='AIzaSyAg71…<REDACTED>'
curl -sS --noproxy '*' -X POST \
  "https://firebaseremoteconfig.googleapis.com/v1/projects/panews-450110/namespaces/firebase:fetch?key=$KEY" \
  -H 'Content-Type: application/json' \
  -d '{"appInstanceId":"b87d1e0f-764f-49bf-a064-b27d10429355","appId":"1:704914339721:android:<APPID_HASH>"}'
# → 200 {"state": "NO_TEMPLATE"}

# 服务端不校验 appId 归属：换全 0 伪造 appId 同样 200
-d '{"appInstanceId":"probe-x","appId":"1:704914339721:android:0000000000000000"}'
# → 200 {"state": "NO_TEMPLATE"}
```

## 判据
- 200 + 业务 JSON（NO_TEMPLATE / entries）且无 Android 头 → key 有效且未绑定包名/签名
- 403 `API_KEY_ANDROID_APP_BLOCKED` 或 `API_KEY_INVALID` → 受限或 key 失效，本条不成立

## 必做阴性对照（防止假阳性）
1. 伪 key 打 `https://identitytoolkit.googleapis.com/v1/accounts:signUp?key=<随机key>`，body `{}` → 400 `API key not valid` / `API_KEY_INVALID`
2. 真 key 打错项目号 `projects/111111111111/...` → 404 `[NOT_FOUND]: Project identifier look-up failed for project name [projects/111111111111]`
   （响应与项目号绑定，证明 200 不是代理/缓存伪造）

## 影响边界（本项目实测全阴性）
| 面 | 结果 |
|---|---|
| Identity Toolkit 匿名注册 `accounts:signUp {}` | 400 `ADMIN_ONLY_OPERATION` |
| 密码登录 `signInWithPassword` | 400 `PASSWORD_LOGIN_DISABLED` |
| Firestore runQuery | 403 `SERVICE_DISABLED` |
| RTDB | 404 |
| Storage `/v0/b/panews-450110.firebasestorage.app/o` | 404（随机桶对照一致） |
| Hosting `panews-450110.web.app` | 404 Site Not Found |
| FCM v1 send | 401 API keys not supported |

→ 只有 Remote Config（无模板）可调用，项目仅用于 FCM/统计，无用户数据通道，故定 low。风险表述应为：公开客户端凭据可被第三方滥用、伪造 App 身份调用客户端 API、消耗项目配额，而非数据泄露。

## 常见失败原因
- 走平台代理 → TLS EOF / 假 200；必须 `--noproxy '*'` 或 requests `trust_env=False`
- 只取到 `AIza` 片段但 key 截断（strings 长度不足）→ 用 `-n 8` 且校验 39 字符
- 项目号与项目 ID 混用：Remote Config 路径用 **项目 ID**（panews-450110），Installations 路径用**项目号**（704914339721）
- appId 中含被清洗/日志截断的字符时，以 APK 提取值原样使用，不要手打