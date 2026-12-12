# Front 帮助中心悬空 CNAME 判定（frontkb.com → Fastly）

## 前置条件
- 只读，零凭据/零账号；不需要目标配合。
- 可解析 DNS（dig）并能直连 80/443；本机挂代理或 fake-ip 时 curl 必须 `--noproxy '*'`，dig 直连。
- 不向任何第三方平台注册/认领资源（认领属越界写操作，需单独授权）。

## 复现步骤（2026-11-18 在 help.dexscreener.com 实测）

```bash
SUB='help.dexscreener.com'
APEX='dexscreener.com'
FRONT='dexscreener.frontkb.com'
PARENT_NS=$(dig +short NS "$APEX" | head -1)   # toby.ns.cloudflare.com

# ① 父区权威 CNAME
dig +short CNAME "$SUB" @$PARENT_NS
# → dexscreener.frontkb.com.
dig +short CNAME "$SUB" @zelda.ns.cloudflare.com
# → dexscreener.frontkb.com.（双权威一致，非递归缓存假象）

# ② TLS 层：证书 SAN 不含该主机
curl -sk --noproxy '*' "https://$SUB/"
# → HTTP/2 421
#   Requested host does not match any Subject Alternative Names (SANs)
#   on TLS certificate [...] in use with this connection.

# ③ Fastly 边缘明文判据
curl -s --noproxy '*' "http://$SUB/"
# → HTTP/1.1 500 Internal Server Error
#   Server: Varnish
#   <title>Fastly error: unknown domain help.dexscreener.com</title>
#   Fastly error: unknown domain: help.dexscreener.com. Please check that this
#   domain has been added to a service.

# ④ Front 内置默认域是否被认领
curl -sk --noproxy '*' "https://$FRONT/"
# → HTTP/2 404
#   <title>Domain not found</title>

# ⑤ 证书历史（判断服务何时下线）
curl -sk "https://crt.sh/?q=$SUB&output=json" | jq -r '.[].not_before' | sort | tail -3
# → 14 张证书，最后 not_before=2024-12-25T19:22:44（Let's Encrypt R11），此后停发
```

## 阴性对照
- `docs.dexscreener.com` → CNAME `796a5e3049-hosting.gitbook.io`，`https://docs.dexscreener.com/` 返回 200「FAQ | DEX Screener - Docs」= 正常 SaaS 记录。
- 随机 8 位子域无 A/CNAME 应答 → 父区无泛解析。
- 若父区有 wildcard，随机子域也会解析，必须先用随机名排除。

## 判据
| 证据 | 含义 |
|---|---|
| 父区权威仍有 CNAME → `<tenant>.frontkb.com` | 记录未清理，链仍指向 Front |
| Fastly 回 `unknown domain <sub>`（500/Varnish） | 该 Host 已从 Fastly 服务移除 → 悬空 |
| TLS 421 SAN 不匹配 | 证书不是为该主机签发的 |
| `https://<tenant>.frontkb.com/` 404 `Domain not found` | Front 侧无活跃实例/未被认领 |
| crt.sh 证书停发 | 帮助中心约 2024-12 后下线，DNS 未同步清理 |

## 影响面与升级边界
- 当前定性：悬空 DNS 记录（dangling CNAME），品牌/钓鱼风险，low。
- **不能直接写"已接管"**：Front 自定义域通常要求在租户侧新增指向 Fastly 的 CNAME 完成所有权验证，仅认领 Front 内置 `<tenant>.frontkb.com` 大概率无法顶替品牌子域。顶替需注册第三方 Front 账号并实际认领（越界写操作），未实测前保持不确定。
- 会话面：实测 apex/www/api/trade/marketplace 仅下发 `__cf_bm`（HttpOnly; SameSite=None; Secure; Domain=dexscreener.com），无 JS 可读会话 Cookie → 无会话劫持立足点。
- 品牌侧 DNS 由 Cloudflare 托管、域 2031 年到期、AXFR 被拒，无可劫持的父区面。

## 常见误判
1. 只查递归解析器 → 看到缓存里的旧 CNAME 或 NXDOMAIN，必须问父区权威 NS。
2. 本机 fake-ip 代理把域名解到 198.18.x，curl 又不加 `--noproxy '*'` → 得到假的 200/超时。
3. 把 Fastly 421 当作"服务正常、只是证书配错"，漏看 500 页里的 `unknown domain` 文案。
4. 见到 SaaS 子域就判可接管，没检查该 SaaS 的自定义域验证机制（Front/GitBook/Freshdesk 各不相同）。