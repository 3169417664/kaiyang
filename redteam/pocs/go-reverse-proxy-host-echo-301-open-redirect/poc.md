# 自建 Go 前置反代 Host 回显式 301 开放重定向

## 0. 结论

80 端口上的自建 Go 前置反代，只要请求 `Host` 含小写 `www` 就返回 `301`，
并把该 Host（**任意域名**）连同原路径/查询串逐字拼进 `Location`，不做任何白名单校验。
可用作钓鱼首跳、伪装"看起来是官网域名"的跳转链。

## 1. 前置条件

- 无需任何凭据/Cookie。
- 请求走 **80 明文**端口（443 不触发）。
- 请求 `Host` 头含小写字样 `www`。

## 2. 复现

```bash
IP='<target-ip>'; VH='www.<attacker-domain>.example'

curl -sS --noproxy '*' -H "Host: $VH" -D - -o /dev/null "http://$IP/"
```

```http
HTTP/1.1 301 Moved Permanently
Content-Type: text/html; charset=utf-8
Location: https://www.<attacker-domain>.example/
Content-Length: 0
```

带路径与查询串同样原样拼接：

```bash
curl -sS --noproxy '*' -H "Host: $VH" -o /dev/null -w 'code=%{http_code} loc=%{redirect_url}\n' \
  "http://$IP/signin?x=1"
# code=301 loc=https://www.<attacker-domain>.example/signin?x=1
```

## 3. 触发条件的准确刻画

- Host **含小写 `www` 子串** → 301；否则 200（body 恰 1 字节 `1`）。
  实测：`www.x` → 跳；`wwww.x` → 跳；`www.ok.x` → 跳；`wwwx.x` → 跳；`www.x.evil.cc` → 跳；
  `api.x` / `x` / 无 Host(HTTP/1.0) → 200 不跳。
- **只有 80 端口触发**；443 上同一 Host 落到 nginx 默认 404（200/138B）。
- 结论：判定逻辑是 `strings.Contains(strings.ToLower(host), "www")`，
  **不是** vhost 绑定、也不是站点白名单。

## 4. 判据（四条齐 = 成立）

1. 任意 Host 返回 301；
2. `Location` 的域名段逐字等于请求 Host；
3. 路径与查询串原样保留；
4. **阴性对照**：不含 `www` 的 Host 不跳转。

第 4 条最重要 —— 少了它无法区分"Host 回显"与"站点自己的固定跳转"。

## 5. 影响边界（别夸大，定级 low）

- 需要受害者访问 `http://<任意含 www 的域名>/` 且该域名解析到本 IP，或攻击者能控制受害者的 Host 头；
- 不能读数据、不能改配置；典型用途是钓鱼首跳 + 视觉上"像官网"的 URL；
- 若前置有缓存层，可顺带评估缓存投毒面（本例未见）。

## 6. 同类对照与探测建议

- nginx 的 `return 301 https://$host$request_uri` 是同族问题（见 kb#27804），但触发面更宽（任意 Host 都跳）。
- 本条的差异：**自定义字符串匹配**触发 → 探测时不要只试标准域名，
  要试 `wwwx.<domain>`、`wwww.<domain>`、`www.ok.<domain>`、`<domain>.evil.cc` 等变体，
  才能确定判据是"包含 www"而不是"等于 www"。

## 7. 检索词

open redirect、开放重定向、Host 头、Location 回显、301、Go 前置反代、$host$request_uri、钓鱼首跳