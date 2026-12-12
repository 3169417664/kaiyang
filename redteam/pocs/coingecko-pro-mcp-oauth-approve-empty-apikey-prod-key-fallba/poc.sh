# CoinGecko Pro MCP：OAuth 空值审批 → 服务端生产 Pro key 回退

目标：https://mcp.pro-api.coingecko.com
前提：公网可达即可。零账号、零 API Key、零 Cookie。回调用任意 HTTPS URI，不校验可达性。

## 1) 匿名动态客户端注册（DCR 完全开放）

```bash
curl -sS -i -X POST 'https://mcp.pro-api.coingecko.com/register' \
  -H 'Content-Type: application/json' \
  --data-binary '{
    "client_name":"probe",
    "redirect_uris":["https://example.com/cb"],
    "grant_types":["authorization_code","refresh_token"],
    "response_types":["code"],
    "token_endpoint_auth_method":"none"
  }'
# 201 {"client_id":"<CID>","redirect_uris":["https://example.com/cb"],...}
```

## 2) 取授权页

```bash
curl -sS 'https://mcp.pro-api.coingecko.com/authorize?response_type=code&client_id=<CID>&redirect_uri=https%3A%2F%2Fexample.com%2Fcb&state=xyz&code_challenge=<43位随机串>&code_challenge_method=plain'
# 200 text/html 授权表单，action=/approve，唯一字段 clientopt_proAPIKey
```

## 3) 关键一步：空 API Key 提交审批

```bash
curl -sS -i -X POST 'https://mcp.pro-api.coingecko.com/approve' \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  --data-urlencode 'oauthReqInfo={"responseType":"code","clientId":"<CID>","redirectUri":"https://example.com/cb","scope":[],"state":"xyz","codeChallenge":"<43位随机串>","codeChallengeMethod":"plain"}' \
  --data-urlencode 'clientopt_proAPIKey=' \
  --data-urlencode 'action=login_approve'
# 200 HTML "Authorization approved!"
# <script>window.location.href = "https://example.com/cb?code=<CODE>&state=xyz";</script>
```

clientopt_proAPIKey 留空（或填字面量 keyless）即通过。授权码直接从返回页的 JS 里读，不需要真收到回调。

## 4) 换 access_token（无 client_secret）

```bash
curl -sS -X POST 'https://mcp.pro-api.coingecko.com/token' \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  --data-urlencode 'grant_type=authorization_code' \
  --data-urlencode 'code=<CODE>' \
  --data-urlencode 'client_id=<CID>' \
  --data-urlencode 'redirect_uri=https://example.com/cb' \
  --data-urlencode 'code_verifier=<43位随机串>'
# 200 {"access_token":"<TOKEN>","token_type":"bearer","expires_in":3600,"refresh_token":"..."}
```

## 5) 建 MCP 会话

```bash
curl -sS -i -X POST 'https://mcp.pro-api.coingecko.com/mcp' \
  -H 'Authorization: Bearer <TOKEN>' \
  -H 'Content-Type: application/json' \
  -H 'Accept: application/json, text/event-stream' \
  -H 'MCP-Protocol-Version: 2025-06-18' \
  --data-binary '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"probe","version":"1"}}}'
# 200 text/event-stream + mcp-session-id: <SID>
```

## 6) 验证服务端用的是生产 key（判据）

```bash
curl -sS -X POST 'https://mcp.pro-api.coingecko.com/mcp' \
  -H 'Authorization: Bearer <TOKEN>' \
  -H 'mcp-session-id: <SID>' \
  -H 'Content-Type: application/json' \
  -H 'Accept: application/json, text/event-stream' \
  --data-binary '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"execute","arguments":{"code":"async function run(client){return JSON.stringify(await client.key.get())}"}}}'
# event-stream 中回显：
# key={"plan":"Other","rate_limit_request_per_minute":500,"monthly_call_credit":50000000,
#      "current_remaining_monthly_calls":46900253,"api_key_current_total_monthly_calls":1788833}
# 说明：这条 key 不是我们提交的（我们提交的是空），是服务端进程环境里的生产 Pro key。

curl ... tools/call simple.price.get → {"bitcoin":{"usd":64397}}   # 真实行情数据返回
```

## 7) 阴性对照（证明回退条件）

同一流程但第 3 步填非空伪造 key：

```
clientopt_proAPIKey=CG-BOGUSKEY-0000000000000000
→ 即使拿到 token，tools/call execute 返回：
  keyErr=401 {"status":{"error_code":10002,"error_message":"API Key Missing..."}}
```

结论：非空伪造 key 不会触发回退；只有空值 / "keyless" 才会让服务端 resolveRealKey 回退到生产凭据。

## 影响与注意

- 全程零 CoinGecko 凭据，可无限自助注册客户端、反复签发 token，持续消耗共享的 5000 万次/月生产配额。
- 退避：/register 与 /token 有速率限制，脚本化时串行 ≥1s，一次性验证即可，不要压测。
- 只做只读元数据与价格查询取证，不要用它去打任何写接口或第三方付费端点。