# 401/22B vs 404/22B：后台路由存在性 oracle + cookie access_token 承载位

## 一、两条基线
| 请求 | 状态 | 体积 | body |
|---|---|---|---|
| `GET /admin/<真实路由>` | 401 | 22B | `{"detail":"未登录"}` |
| `GET /admin/<不存在路径>` | 404 | 22B | `{"detail":"Not Found"}` |

体积相同 ⇒ **不能用长度判据**；状态码 + 文案双重可分 ⇒ 零凭据即可判定任意 `/admin/**` 是否真实挂载。
这直接推翻了「/admin/* 前缀统一 401」的推断（此前基于该推断把后台面记作不可枚举）。

## 二、cookie 承载位对照矩阵（8 名 × 非空无效值）
| Cookie 名 | 结果 |
|---|---|
| **access_token** | 401 / **37B** `{"detail":"凭证无效或已过期"}` ← 进入令牌校验分支 |
| session / admin_session / sid / auth / token / is_admin / role | 401 / 22B `{"detail":"未登录"}` |
| access_token=空 | 401 / 22B `{"detail":"未登录"}` |

⇒ 会话承载位唯一确定为 **cookie `access_token`**：非空即进入校验，空值等同未登录。
并且该 cookie 名在 `/api/v1/openapi.json` 的 `securitySchemes` 中被显式声明为 `in: cookie` 的 apiKey 方案 —— 此前 25 发基于 `Authorization: Bearer` / `X-API-Key` 头的认证矩阵**从未测过这条 cookie 传输位**，构成一条明确的未测绕过路径。

## 三、复现脚本
```bash
H=http://<target>:8100
# 基线二连（必须逐字节核对）
curl -sS --noproxy '*' -o /dev/null -w 'unknown %{http_code} %{size_download}B\n' "$H/admin/zz_nonexist_9f3a"
curl -sS --noproxy '*' -o /dev/null -w 'known   %{http_code} %{size_download}B\n' "$H/admin"

# 路由枚举
python3 - <<'EOF'
import http.client
H, P = "<target>", 8100
for c in ["", "/", "/login", "/dashboard", "/users", "/cards", "/orders",
          "/events", "/bins", "/bin-history", "/settings", "/api-keys",
          "/logs", "/wd", "/zz_nonexist_9f3a"]:
    conn = http.client.HTTPConnection(H, P, timeout=8)
    conn.request("GET", "/admin" + c)
    r = conn.getresponse(); b = r.read()
    print(r.status, len(b), "/admin" + c)
    conn.close()
EOF

# cookie 矩阵
for k in access_token session admin_session sid auth token is_admin role; do
  printf '%-14s ' "$k"
  curl -sS --noproxy '*' -o /tmp/b -w '%{http_code} %{size_download}B ' \
       -H "Cookie: $k=probe_invalid_token_9f3a" "$H/admin"; cat /tmp/b; echo
done
```

## 四、常见失败原因
- 所有 `/admin/**` 同一状态码 → 真的是统一拦截墙，本条不成立（但本身是好的阴性情报）
- 全部 404 → 后台前缀不是 `/admin`；从前端静态 JS（`/api/v1/static/*.js`）或 `/docs/api` 里找真实路由
- 长度抖动 → 走了代理；改 `--noproxy '*'`，用 `size_download` 而不是 body 关键字做判据
- 非空 cookie 仍 22B「未登录」→ 该实例用 Header 承载或 cookie 名不同，逐个试 `Authorization` / `X-API-Key`
- 目标开在域名而非 IP 上 → 用 `--resolve <domain>:8100:<ip>` 保持 SNI 与 Host

## 五、影响与定级
- 单独看是 low：只泄露"某后台路由是否存在"，不含数据、不建立会话
- 价值在于**给出精准的攻击面地图**：哪些 `/admin/**` 值得投入凭据验证、哪些模块存在（用户/卡/订单/BIN/事件/API Key）
- 并**修正了一条原本被误判为"不可枚举"的面**，同时指出一条从未被测的认证传输位（cookie `access_token`）→ 后续若拿到任意 token，应优先用 cookie 形态打，而不是重复试 Header

## 六、修复建议
1. 未认证时对所有 `/admin/**`（含不存在路径）返回同一状态码与同一 envelope，避免存在性差分
2. 认证中间件按前缀统一挂载，而不是逐路由装饰
3. OpenAPI 若声明 cookie 鉴权，需与实现一致；不要在文档里暴露完整的后台路由清单
4. 对 `/api/v1/openapi.json`、`/docs` 做鉴权或下线