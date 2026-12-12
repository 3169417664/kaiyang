# Next.js /_next/image 内网 oracle 判据证伪（负面情报）

## 被推翻的两条读法

| 档位 | 常见误读 | 实测真相 |
|---|---|---|
| `500 / 21B / "Internal Server Error"` | 「连不上 / 内网不可达 / 被过滤」 | 无判别力。目标自身必然在线的主机也回这一档 |
| `403 / 57B / "url parameter is valid but upstream response is invalid"` | 「已与上游完成 HTTP 会话」的通用判据 | 只在被 remotePatterns 显式放行的主机族（如 banner.picasso12.com）上出现 |
| `400 / 65B / "Unable to optimize image and unable to fallback to upstream image"` | 与上面两档混用 | 相对路径形态 `url=%2F<path>` 独有，第三条代码路径 |
| `400 / 30B / "url parameter is not allowed"` | —— | 这是唯一稳定可信的白名单拒绝档，只对 http:// 前缀出现 |

## 决定性对照实验（一次即可复现）

```
# 1. 直连证明该路径必然在线
curl -sk "https://<target>/th/health"     → 200 / 2B / "OK"

# 2. 同一 URL 经优化器投递
curl -sk "https://<target>/_next/image?url=<enc https://<target>/th/health>&w=64&q=75"
    → 500 / 21B / t=24.10s      ← 与内网靶同一档

# 3. 目标自身 favicon（合法 ICO）
url=<enc https://<target>/favicon.ico   → 500 / 21B / t=23.81s

# 4. 公网必然可达，却落"快档"
url=<enc https://example.com/>          → 500 / 21B / t=4.91s

# 5. 白名单主机 + 关闭端口，同样落"快档"
url=<enc https://<allowlisted-host>:1/x.png>  → 500 / 21B / t=4.42s
```

结论：`500/21` 在「必然在线」和「必然连不上」两种极端上取值相同；时间档位在在线/离线之间交叉（在线 example.com 快、在线自身域慢），两者都不承载可达性。

## 内网靶实测分布（14 发，全部 500/21）

- `membersite-bf-b1.api` `/`、`/api/health` → 500/21 t≈26.3s / 24.8s（复测 24.7s）
- `membersite-bf-b2.api` `/`、`/api/health` → 500/21 t≈23.4s / 23.7s
- `membersite-bf-b3.api` `/`、`/api/health` → 500/21 t≈2.77s / 2.59s（复测 3.56s）
- `127.0.0.1` `/`、`/api/health` → 500/21 t≈2.43s / 2.46s
- `localhost` `/`、`/api/health` → 500/21 t≈3.25s / 3.08s
- b1 端口 `8443 / 9443 / 5001 / 8080` → 500/21 t≈26.0 / 24.5 / 24.2 / 25.3s

零发出现 `403/57`，也零发出现任何非 21B 的差异正文 ⇒ **内网监听状态在此判据下不可判定，只能记空白**。

## 对报告口径的修正建议

若已有 finding 基于该端点声明「优化器确实向任意 https 主机发起 DNS 解析与 TCP 连接」并据此定 medium：
- **可安全保留**：`http://` 前缀落 400/30 而 `https://` 不落该档（白名单对 scheme 判定不对称，observed 且不依赖推断）；被放行主机族内 `200/<len>` 真图片魔数与 `403/57` 两档可复现。
- **必须删改**：「17/17 全部进入实际取数」无法证明（目标自身域名即被挡）；「失败耗时按目标可达性分层」不成立（在线/离线耗时交叉）。
- **定级**：不应仅凭此维升 high。

## 值得另派意图的两条线索

1. `500/21` 对绝大多数 https 主机统一出现，提示 fetch 层可能存在**第二层 egress 限制**，只放行白名单主机族——若属实，真实可打面比原报告窄得多。可专测「白名单族之外是否存在任一能成功取回的 https host」（换同 CDN 兄弟域/子路径/query）。
2. `400/65` 档语义（「unable to fallback to upstream image」）可能比 `500/21` 更接近真实取数结果，是比慢档耗时更有希望的判据源。