# Shorebird / dart_frog 实例：GET /api/v1/users/me 缺鉴权中间件

## 指纹
- 响应头 `x-powered-by: Dart with package:dart_frog`
- `GET /openapi.json` 可拿到 spec（该实例约 388KB / 70 路径）
- 错误体统一为 shorebird 风格：`{"code":"...","message":"...","documentation_url":"https://docs.shorebird.dev/account/api/"}`

## 复现（全程零凭据）

```bash
HOST=slot.yongli88.co      # 换成目标 API 子站；有系统代理务必 --noproxy '*'
IP=47.243.225.16           # 直连源站（SNI 与 Host 必须一致）

# 0) 基线：确认实例不是全站放开鉴权
curl --noproxy '*' -k --http2 -s -D - -o - \
  "https://$HOST/api/v1/apps"
# => HTTP/2 401
#    www-authenticate: Bearer
#    {"code":"user_unauthorized","message":"Unauthorized. Ensure you are authenticated and try again.",...}

# 1) 缺口：未认证请求进入了 user 查询 handler
curl --noproxy '*' -k --http2 -s -D - -o - \
  "https://$HOST/api/v1/users/me"
# => HTTP/2 404
#    content-type: application/json
#    x-powered-by: Dart with package:dart_frog
#    {"code":"user_get_user_not_found","message":"An account for the current user could not be found.",...}
#    401 user_unauthorized 缺席 => 该路由未挂鉴权中间件

# 2) 协议层排除
curl --noproxy '*' -k --http1.1 -s -o - -w '\n[%{http_code}]\n' \
  "https://$HOST/api/v1/users/me"        # 同样 404 160B

# 3) 家族对照（必须全部 401，否则不是"单路由缺口"而是全局失配）
for p in /api/v1/users/me/apps /api/v1/users/me/organizations \
         /api/v1/users/00000000-0000-0000-0000-000000000000 \
         /api/v1/organizations /api/v1/releases /api/v1/apps \
         /api/v1/account /api/v1/auth/user; do
  printf '%-52s ' "$p"
  curl --noproxy '*' -k --http2 -s -o /dev/null -w '%{http_code}\n' "https://$HOST$p"
done
# 期望：全部 401（本实例实测 8/8 = 401, 160B）
```

## 判据
| 现象 | 含义 |
|---|---|
| `401` + `user_unauthorized` | 鉴权中间件生效，正常 |
| `404` + `user_get_user_not_found` | 已越过鉴权层、进入 handler ⇒ 缺中间件 |
| `404` + 空体/HTML | 路径不存在或落到别的 vhost，不算 |

需同时满足：① 基线路由 401；② `/users/me` 非 401 且返回 shorebird 业务错误码；③ HTTP/1.1 与 HTTP/2 一致；④ 家族其余路由仍 401。

## 失败时常见原因
- 本机系统代理把请求拉到 CDN/别的站：一律加 `--noproxy '*'`。
- 证书不匹配（该实例证书与 SNI 不一致）：加 `-k`，并按 `--resolve $HOST:443:$IP` 固定源站。
- 打到了 www/主站而不是 API 子站：先 `GET /api/v1/apps` 看是不是 shorebird JSON 错误体。
- 用了无 Host 头的 HTTP/1.0 或自写裸 h2 客户端但 HPACK/Host 头写错：先用 curl 复核。

## 影响与后续
- 当前不回显用户数据，影响限于：匿名可达该 handler、路由存在性/错误码差异可做 oracle。
- 后续方向：带任意低权账号的 Bearer 复测同路径，看是否返回自身对象再试 IDOR（改 UUID/换 organization）；对同路径穷举 PUT/PATCH/POST/DELETE 与其他方法，缺中间件常是按方法逐个挂载遗漏；结合 `/openapi.json` 找出未在任何 spec 中声明的同族路由。
