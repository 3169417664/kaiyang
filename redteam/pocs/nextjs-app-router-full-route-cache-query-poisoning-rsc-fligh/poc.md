# Next.js App Router 全路由缓存 query 投毒（缓存键=path，query 不入键）

## 根因
Next.js full-route cache（ISR）以 **path 为缓存键、query 不入键**。缓存条目 STALE/过期后的**第一个带 query 的请求**触发后台 revalidate，该请求的 query 串被烤入新缓存副本的 RSC flight 数据（`"c"`/`"q"` 字段与 `__PAGE__?{"next":...}`）。TTL 内任意带不同 query 的无 Cookie 用户都会 HIT 这份毒化副本。

识别特征响应头：
```
cache-control: s-maxage=60, stale-while-revalidate=300
x-nextjs-cache: HIT / STALE / REVALIDATED     （vary 不含 query）
```

## 前置条件
- 目标页为 App Router full-route cache 页面，且其 RSC payload 会渲染 searchParams（本例登录页把 `?next` 烤进 flight；`/casino`、`/terms`、首页 `/?auth=` 同模式）
- 对照：`/register` 页 searchParams 不进 RSC payload → 无毒化载体，该机制对其不成立
- 全程无需任何凭据/Cookie

## 时序复现（两次独立窗口实测有效，窗口时序是成败关键）
```bash
# ① 探测 STALE：以固定无害 query 每 6s 轮询，直到 x-nextjs-cache: STALE（记 T0）
curl -sk -D - -o /dev/null -A "Mozilla/5.0" "https://<target>/login?zz=warm$(date +%s)"

# ② sleep 至 T0+62s：旧条目已过期、上一轮渲染已结束
sleep 62

# ③ 投毒（STALE 窗口后第一个带 query 的请求，其 query 被烤入新副本）
curl -sk -D - -o /dev/null -A "Mozilla/5.0" "https://<target>/login?next=%2Fwallet%3Ffrom%3DATK$RANDOM"

# ④ +5s 受害核验（无 Cookie、不同 query）：
#    判据 = x-nextjs-cache: HIT，body 含 ATK token（×3~4），自身 VIC token 零出现，etag 与毒化副本一致
sleep 5
curl -sk --compressed -A "Mozilla/5.0" "https://<target>/login?next=%2Fwallet%3Ffrom%3DVIC$RANDOM" \
  | grep -o 'ATK[0-9]*' | head
```

## 判据（成立标准）
1. 受害请求（不同 query、无 Cookie）返回 `x-nextjs-cache: HIT` 且 etag 与投毒副本相同；
2. 响应体 RSC flight 中 `"c":["","login?next=<ATK的query>"],"q":"?next=<ATK的query>"`、`"children":["__PAGE__?{\"next\":\"<ATK值>\"}"...]` —— 是**攻击者首请求的 query** 而非受害者自己的；
3. marker 出现 ×3~4 次、受害者自有 marker ×0。

首页同法：投毒 `GET /?auth=register&next=%2Fwallet%2F<marker>`，任意 `GET /?zz=<任意>`（无 Cookie）→ HIT 且 body 含该 marker ×4、`auth=register` ×2。

## 客户端利用面：已被证否（重要 negative，打同类目标先做这一步）
- 浏览器确实取到毒化副本：Chrome headless + CDP 实测文档 `x-nextjs-cache: HIT`、etag 与毒化副本一致、HTML 内 marker ×3。
- 但 auth 弹窗事件 `luckone-auth-open detail.next = 真实 query`（两次实测均为受害者自己的值，非毒化 marker）——客户端 `useSearchParams` 实际取自 `window.location.search`，登录后同源跳转劫持**不成立**。
- 证伪条件：若客户端消费毒化 RSC，弹窗 detail.next 应为毒化 marker；实测为真实 query。
- 教训：前端 bundle 静态链路看似成立（弹窗 tab/next/invite 全部取自 useSearchParams、postAuthTarget 毒化 next 优先）≠ 端到端成立，必须做浏览器级受害会话验证再定级。

## 其他已证否维度
- `Host: evil.example` / `X-Forwarded-Host` / `X-Forwarded-Proto` 变体响应 md5 完全不变 → host 维度无键输入不影响此副本，排除 host 投毒路线。
- 第三方 next 值（`next=https://evil.example/...`）同样被烤入/分发，但受 safeNext 同源校验（拒非 `/` 开头、拒 `//`、拒跨 origin）。

## 失败时常见原因
1. **ISR revalidate 单飞**：STALE 期间的并发请求被去重，投毒请求必须是"条目刚过期且无在途渲染"后的第一个请求（探测到 STALE 后 sleep ~62s 再发，别在 STALE 一出现就发）。
2. 目标页 searchParams 不进 RSC payload（如 /register 对照页）→ 无毒化载体，换页面。
3. 前置 CDN/网关把 query 纳入缓存键 → 不同 query 各自 MISS，无跨用户共享（先随机 query 双发对比 etag/MISS 确认）。
4. 命中 HIT 但 body 无 marker：命中了未被毒化的旧副本，等下一轮 TTL 过期重试。
5. vary/Cookie 使缓存按用户分桶 → 用无 Cookie 请求核验。

## 影响定级
按「RSC 毒化内容跨用户分发（跨用户缓存内容篡改/完整性）」medium（low~medium 区间上限）；客户端劫持被证否时不升级。无凭据、单请求、60s TTL 内影响该页全部无 Cookie 访客。

## 实证溯源
2026-11-04 于 https://ubetasia.com 两次独立窗口复现（etag hbyjeh0t8x9dfo / georqxd5w29dgi / a9b2kh94t99dgx），首页同型复现（etag qlmkqcvzdg9dmw），/register 对照 441660B 同副本 etag uruwtxt9qs9dg9、token 零出现。