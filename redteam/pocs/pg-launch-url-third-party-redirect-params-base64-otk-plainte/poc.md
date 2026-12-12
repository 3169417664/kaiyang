# 游戏平台 launch → 第三方跳转域 URL 明文泄露玩家 otk

## 结论
- `POST /ruoyi-pankou/pggame/launch` 返回的 `data.url` 指向**与平台域、游戏域都不同的第三方注册域**：`https://<THIRD_PARTY_DOMAIN>/start6.html?params=<BASE64>`。
- `params` 做 URL 解码 + base64 解码后，`f[].u` 是完整游戏页 URL，里面 `?ot=<OTK>` 就是玩家会话令牌，明文。
- 浏览器会实际 GET 这个 URL，于是 otk 进入：第三方域访问日志、其 CDN 边缘日志（本例 kiwicdn）、TLS 中间设备、玩家浏览器历史/截图。
- 同一 otk 还以明文 form 参数出现在 `POST /web-api/game-proxy/v2/Resources/GetByResourcesTypeIds` 的请求体里，经 api 域/CDN 再次落日志。
- 影响承接：otk 是非一次性、无客户端/IP 绑定的长效 bearer（见 kb:`pg-游戏供应商-game-api-verifyoperatorplayersession-玩家-otk-非一次性-无客`），因此能读到上述任一处的角色即可长期重放该玩家的**供应商侧游戏会话**。范围仅限供应商游戏会话，不包含平台账号、后台或资金控制权。

## 前置条件
1. 目标平台存在 launch 类接口，返回值不是游戏页本身而是跳转 URL；
2. 一个有效会员 JWT（通常可自助注册）；
3. 一个可用 gameCode/gid（本例 65，platType=pg）；
4. 直连出口（`curl --noproxy '*'` / `requests(trust_env=False)`）。

## 复现步骤

### 1) 取 launch 下发 URL
launch 的 body 是该前端自己的信封加密格式，解密后的语义字段：

```http
POST /ruoyi-pankou/pggame/launch HTTP/1.1
Host: <OPERATOR_SITE>
Content-Type: application/json
Authorization: Bearer <JWT>

{"gameCode":"<gid>","ingress":"1","lang":"zh","returnUrl":"https://<OPERATOR_SITE>","platType":"pg","token":"<JWT>"}
```

```http
HTTP/1.1 200 OK
{"code":"200","success":true,"data":{"url":"https://<THIRD_PARTY_DOMAIN>/start6.html?params=<BASE64>"}}
```

判据：`data.url` 的 host 与平台域、游戏域均不同。

### 2) 解码 params

```bash
python3 - <<'EOF'
import base64, json, urllib.parse, sys
p = urllib.parse.unquote(sys.argv[1])
p += '=' * (-len(p) % 4)          # 补 padding；URL-safe 时用 urlsafe_b64decode
print(json.dumps(json.loads(base64.b64decode(p)), ensure_ascii=False, indent=2))
EOF
```

输出形如：

```json
{"f":[{"u":"https://<GAME_WEB_HOST>/<gid>/index.html?ot=<OTK>&btt=1&oc=0&gid=<gid>&ops=<玩家pgid>&l=zh"}]}
```

`ot=<OTK>` 即会话令牌，与游戏页完整 URL 一起明文。

### 3) 证明第三方域实际收到
用 Playwright/CDP 打开第 1 步拿到 URL，抓全部请求：
- 记录到 `host=<THIRD_PARTY_DOMAIN>` 的 GET，query 原样是 `params=<BASE64>`；
- 随后 302/跳转到游戏页；
- 对照组：`ot` 只出现在 `<GAME_WEB_HOST>` 的文档 URL 中，外部静态资源请求的 Referer 为 origin-only（不含 ot）。

### 4) 明文暴露面二次确认
```http
POST /web-api/game-proxy/v2/Resources/GetByResourcesTypeIds HTTP/1.1
Host: <GAME_API_HOST>
Content-Type: application/x-www-form-urlencoded

du=https%3A%2F%2F<GAME_WEB_HOST>&rtids=7&otk=<OTK>&btt=1&wk=0_C&atk=<ATK>&pf=1&gid=<gid>
```
```http
HTTP/1.1 200 OK
（返回该 otk 对应玩家资源）
```

### 5) 影响承接（另条弹药，不在此重复）
拿到 otk 后走 `kb:pg-游戏供应商-game-api-verifyoperatorplayersession-玩家-otk-非一次性-无客`：
同 otk 可反复换新 atk、不绑客户端/IP、旧 atk 不失效 → 供应商侧玩家会话长期重放。
业务二进制接口另有会话绑定（`{"err":{"cd":"1302","msg":"Invalid player session"}}`），不能改余额/跨账号。

## 判据
1. `data.url` host ≠ 平台域/游戏域；
2. params 解码后 `f[].u` 含 `?ot=<值>`；
3. 抓包确认该 URL 被发往第三方域；
4. api 请求体同样明文带 otk。
四条全中 = 令牌对第三方域及中间层明文暴露。

## 失败 / 误判常见原因
- params 是 URL-safe 或去 padding 的 base64，直接 `b64decode` 报错 → 先 `unquote` 再补 `'='`，必要时 `urlsafe_b64decode`；
- JWT 过期或 launch 需要更高会员等级 → 重新登录取新 JWT；
- 信封加密没还原对、body 被服务端拒 → 对照前端 JS 的加密实现，不要自己编；
- 本机挂代理返回代理页 → 假 200/假 JSON，必须 `--noproxy '*'`；
- 把 otk 当 atk 直接打业务接口 → 报会话无效，otk 只能走 `verifyOperatorPlayerSession`；
- otk 有过期时间，抓包与解码拖太久会失效 → 重新 launch。

## 修复建议
- 跳转页不要把整段游戏页 URL 编码进 query；改服务端 302 + 一次性短票，令牌只走 POST/Header；
- 第三方域与游戏域同注册方、同日志域，避免明文令牌跨出信任边界；
- otk 一次性化 + 短 TTL + 绑定客户端/IP/UA 或要求签名；
- 业务请求体中不要使用 otk，改用短时 atk。

## 证据产物
playwright 抓包 `net_capture3.json`（105 条请求）、launch 原始响应与解码结果（task#16 / i28639）。