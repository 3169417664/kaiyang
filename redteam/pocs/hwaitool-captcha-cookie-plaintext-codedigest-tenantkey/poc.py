# 图形验证码答案摘要以明文 JSON 放进 Cookie（只有 HMAC 完整性，无加密）

## 前置
- 零账号/零 Cookie/零 Token
- 直连（`curl --noproxy '*'`），串行 ≥2s

## 步骤

1) 取一次登录验证码
```
GET /api/auth/captcha?purpose=login
→ 200
Set-Cookie: <name>=<base64url(JSON)>; Path=/; HttpOnly; ...
```

2) 解码 Cookie（base64url 后直接是 JSON，无需密钥）
```python
import base64, json
raw = cookie_value
pad = '=' * (-len(raw) % 4)
print(json.dumps(json.loads(base64.urlsafe_b64decode(raw + pad)), ensure_ascii=False, indent=2))
```

解出的字段（实测）：
```json
{
  "codeDigest": "<答案的摘要>",
  "challengeId": "...",
  "expiresAt": 1762…,
  "nonce": "...",
  "authTenantKey": "agent:cmq838c32001y2pwvh29npoh"
}
```

3) 判据
- Cookie 里能直接读到 `codeDigest`（答案的摘要值）、`challengeId`、`expiresAt`、`nonce`
- 还带内部租户键 `authTenantKey=agent:<cuid>`（跨租户标识，不属于客户端需要的信息）
- 结构上只有 HMAC 完整性保护（改一个字节会导致校验失败），**没有加密**：读是免费的

4) 影响面（分档写清）
- 已证：敏感元数据 + 内部租户键明文下发到客户端。
- 未证（推断）：若 `codeDigest` 是答案空间的直接摘要，字符集 31^5 ≈ 28,602,151 可离线穷举，穷举出答案后再去提交对应 challenge。**本条未做该穷举**，不得在报告里当成已验证。

## 判据
- Cookie 值为 base64url(JSON) 且解码后含答案相关字段 ⇒ 明文下发成立。
- 只看到 `challengeId`/`expiresAt`（无答案摘要）⇒ 只是会话标识，不构成本条。

## 常见失败原因
- Cookie 值有多层编码（先 base64url 再 JSON 字符串再 base64）→ 逐层解，别一次解不出就判"加密了"。
- 值被签名包裹（`<b64>.<hmac>`）→ 取第一个 `.` 之前的部分解码。
- 站点每次请求换 Cookie 且旧值立即失效 → 必须在同一会话内解码与提交。
- 把"离线穷举可行"直接写成"已验证可绕过验证码" ⇒ 越界结论，必须实际跑通提交才算。