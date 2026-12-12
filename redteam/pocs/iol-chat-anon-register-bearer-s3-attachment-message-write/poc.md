# 匿名自注册 → 老门户会话 → 生产客服/LLM 聊天 Bearer → 真实上传附件与写入消息

## 链条
gateway（匿名自助注册）→ 老门户登录 → TokenRefresh 换 chat Bearer → chat 生产后台上传/写消息

## 前置
- 无需任何既有客户/员工身份；注册接口不校验邮箱归属（任意域名邮箱）。
- 需直连：`curl --noproxy '*' --http1.1`（Cloudflare 前置，限速 ≥4s/请求）。
- 令牌有效期约 15 分钟，过期重走第 4 步。

## 步骤
    # 1) 匿名注册业务账号
    POST https://<gateway>/business-account/register?api-version=1
    Content-Type: application/json
    {"email":"<任意未注册邮箱>","password":"<自定口令>","origen":1,"version":1}
    → 200，返回 access_token/refresh_token

    # 2) 取门户会话种子
    GET https://<portal>/Ingresar              # 无 Cookie
    → Set-Cookie: __sidglobal=<...>; domain=<base>

    # 3) 门户登录
    POST https://<portal>/Ingresar
    Content-Type: application/x-www-form-urlencoded
    Cookie: __sidglobal=<...>
    Usuario=<邮箱>&Password=<口令>&UrlRedireccion=&FingerprintId=<随机指纹>
    → 302 + Set-Cookie: <CMS cookie>

    # 4) 换 chat Bearer
    POST https://<api-host>/TokenRefresh/Refresh
    Content-Type: application/json
    Origin: https://<api-host>
    Cookie: __sidglobal=<...>; <CMS cookie>=<...>
    {}
    → 200 {"success":true,"access_token":"<长 JWT>"} + Set-Cookie x-iol-chat=...

    # 5) 真实上传附件（白名单类型：图片/PDF/Word/Excel/CSV）
    POST https://<chat>/api/v1/chats/attachments?product=<product>
    Authorization: Bearer <token>
    x-iol-client: chat-widget
    x-iol-fingerprint: <同一指纹>
    Origin: https://<chat>
    -F 'file=@probe.csv;type=text/csv'
    → 201 x-jwt-status: valid {"key":"<uid>/<uuid>/probe.csv","filename":...,"size":...}

    # 6) 写入消息
    POST https://<chat>/api/v1/chats-async
    Authorization: Bearer <token>
    x-iol-client: chat-widget
    {"message":"<唯一标记>","product":"<product>","attachment_keys":["<上一步 key>"]}
    → 202 {"message_id":"<uuid>","status":"sent"}

    # 7) 回读 + 预签名 URL
    GET https://<chat>/api/v1/current-history?product=<product>
    Authorization: Bearer <token>
    → 200 histories 里出现写入的 message 与 attachments[].url（S3 预签名）

    # 8) 回取对象，正文与上传逐字一致
    GET <预签名 URL> → 200

## 判据
- 201/202 且 `x-jwt-status: valid` = 令牌真实生效；
- history 回读到唯一标记 + 附件预览 + 预签名 URL = 写入落地，不是只回显；
- 回取对象内容与投递文件逐字一致 = 确实写入生产存储；
- **阴性对照**：同一请求不带 Authorization → 401 {"detail":"missing JWT token"} / x-jwt-status: missing
  ⇒ 证明不是匿名开放，而是「匿名注册即可拿到的令牌」造成。

## 影响
未验证邮箱的匿名者可向生产客服/LLM 管道注入消息与白名单类型文件，
占用生产对象存储，构成垃圾消息/存储滥用与 LLM 提示注入面。
S3 桶本身私有（未签名 GET / list 均 403 AccessDenied），不要误报为公开桶。

## 失败原因
1. 代理/fake-ip → 假 401/假 200；必须 --noproxy '*'。
2. 未带 x-iol-client / Origin / x-iol-fingerprint → 401/403。
3. 令牌过期（约 15 分钟）→ 重走第 4 步。
4. 注册邮箱已被使用 → 改用随机未注册邮箱。
5. 文件类型不在白名单 → 4xx。
6. 上传/写入接口较慢，超时给足（≥30s）；Cloudflare 前置偶发 502，重试即可。