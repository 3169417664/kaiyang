## 适用条件
前端 bundle 里出现 Firebase config 对象（apiKey/authDomain/projectId/storageBucket/databaseURL/appId），或已知 Google API key。

## 只读验证序列（全部 GET/POST，不创建账号、不发信）
1. 确认 key 有效且取项目号：
   GET https://identitytoolkit.googleapis.com/v1/recaptchaParams?key=K
   → recaptchaSiteKey / producerProjectNumber
2. 测绘 API 服务白名单（用未启用的 Google API 触发明确报错）：
   GET https://www.googleapis.com/youtube/v3/i18nLanguages?part=snippet&hl=en&key=K
   → 403 API_KEY_SERVICE_BLOCKED，details.metadata.consumer="projects/<项目号>"（同时证明 key 归属与受限）
3. 认证面（若已有前序任务自建的测试账号才可用，避免新建）：
   POST https://identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=K
   {"email":"...","password":"...","returnSecureToken":true} → idToken
   POST .../accounts:lookup {"idToken":...} → 账号属性
   注册通道探测（不建号）：POST .../accounts:signUp 用已存在邮箱 → EMAIL_EXISTS
   枚举防护：存在/不存在邮箱 + 错误口令应返回同一 INVALID_LOGIN_CREDENTIALS
4. 数据面（三条都带 idToken 各测一次；全拒绝说明 rules 有效）：
   Firestore: GET https://firestore.googleapis.com/v1/projects/<pid>/databases/(default)/documents/<coll>?key=K
   RTDB:      GET https://<pid>-default-rtdb.firebaseio.com/<path>.json?auth=<idToken>
   Storage:   GET https://firebasestorage.googleapis.com/v0/b/<bucket>/o?key=K  (+Authorization: Bearer)
5. 鉴权头变体：RTDB 用 access_token=<idToken> 返回 Unauthorized request 属正常（应使用 auth=）。

## 判据
- firebase web apiKey 本身设计为公开，单凭「硬编码」不构成漏洞；必须证明 key 增加了可达权限（数据读取/写入/账号接管）。
- 403 API_KEY_SERVICE_BLOCKED = key 有服务白名单（好）；403 PERMISSION_DENIED（Firestore/Storage）与 401 Permission denied（RTDB）来自安全规则，不是 key 无效。
- 只有 rules 放开或 key 能拿管理面数据时才升级为 finding。

## 坑
- createAuthUri 在部分 payload/外部 continueUri 下会 SSL EOF（GFE 层拦截），不要据此判被封或重试。
- bash 里 UID 是只读变量，取 Firebase localId 用 MYID。
- 客户端的读失败可能被 catch{} 静默，看到「应用在读某路径」不等于该路径对外可读。