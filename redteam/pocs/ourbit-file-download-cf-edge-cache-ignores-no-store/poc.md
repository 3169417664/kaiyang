# Ourbit /api/platform/file/download/{fileId}：源站 no-store 被 Cloudflare 边缘忽略

## 一句话结论

源站响应对每个对象都声明 `cache-control: max-age=0, no-cache, no-store`，但 Cloudflare 仍然把 `/api/platform/file/download/*` 的对象写进公共边缘缓存（同 URL 首请求 MISS，1.2 秒后 HIT 且带 `age: 1`）。叠加同目标已确认的「该下载控制器不校验文件归属」，任何一次带权限的取件都会把对象固化进公共缓存：之后匿名者只需知道 fileId 即可复取，且对象删除/撤权后缓存有效期内仍可读。
严重度 low：本质是**缓存策略配置不一致 + 对既有未授权取件的持久化放大**，不是缓存投毒、也不是跨用户串条。

## 前置条件

- 目标站前置 Cloudflare（响应头可见 `cf-cache-status` / `cf-ray`），源站另有一条独立回源通道（本例为 CloudFront）。
- 已知至少一个**存在的 fileId**（可从站点页面/接口正常取到；公开头像类对象即可，无需登录）。
- 零 Cookie / 零 Token。**必须 `curl --noproxy '*'` 直连**：该类域名对平台 mitmproxy 出口 TLS 断连，走代理会得到全假阴性（连不上或响应被改写）。
- 串行间隔 ≥1.05s —— 要跨过 age 起算点才看得到 HIT。

## 复现步骤

```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
B='https://www.ourbit.io'; FID='<存在的 fileId>'; URL="$B/api/platform/file/download/$FID"

# ① 首轮：MISS，且头里同时有 no-store
curl -sS --noproxy '*' -A "$UA" -D r1.hdr -o r1.bin "$URL"
grep -Ei '^(HTTP/|cache-control|cf-cache-status|age|content-type|accept-ranges|last-modified)' r1.hdr
md5sum r1.bin; wc -c < r1.bin
# 实测：HTTP/2 200 | 8054B | image/png | cache-control: max-age=0, no-cache, no-store
#       cf-cache-status: MISS | accept-ranges: bytes | last-modified: ...

sleep 1.2

# ② 次轮：HIT + age，body 必须逐字节一致
curl -sS --noproxy '*' -A "$UA" -D r2.hdr -o r2.bin "$URL"
grep -Ei '^(HTTP/|cf-cache-status|age)' r2.hdr
cmp r1.bin r2.bin && echo IDENTICAL
# 实测：HTTP/2 200 | 8054B | 同一条 no-store | cf-cache-status: HIT | age: 1
#       md5 e25d40b6f0c6b840ff81833c648663cc 与首轮完全一致
```

## 判据

| # | 判据 | 实测 |
|---|---|---|
| A | 同一 URL 两轮 MISS → HIT，且 `age ≥ 1`，body `cmp IDENTICAL` | ✅ MISS→HIT age=1/2/3，含 REVALIDATED |
| B | 同一响应里 `cache-control: ... no-store` 与 `cf-cache-status: HIT` 并存 | ✅ 直接证明源站语义被边缘忽略 |
| C | 缓存键含完整路径（含 fileId）：不同 fileId 各自成键、md5/字节数互异 | ✅ 8054B/e25d40b6、24388B/d885d93b88、41B/52eae3a4 |
| D | 非该前缀路径不出现 HIT/age（排除全局兜底） | ✅ /、/en-US、login、robots.txt、sitemap.xml、/_next/static、/_next/image、静态后缀全 DYNAMIC 无 age |
| E | 无 unkeyed header 载体（排除缓存投毒） | ✅ 15 类头变体（X-Forwarded-Host / X-Forwarded-Proto / X-Original-URL / X-Rewrite-URL / X-Forwarded-Prefix / X-Host / Authorization / 各类 token / platform / is-app / language）响应体恒 8054B、md5 恒 e25d40b6，逐字节一致 |

## 影响边界（不要夸大）

**已成立**：源站 `no-store` 被边缘忽略，该前缀存在真实公共缓存条目；匿名者可直接复取已被缓存的对象（只需 fileId）。

**未成立**：
1. 无跨用户/跨对象串条（缓存键含 fileId，三者 md5 互异）；
2. 无 XFH / Origin / 任何请求头注入到缓存体（15 类头变体逐字节同 md5）；
3. 无缓存投毒 —— HTML/SSR 面（/、/en-US、futures 子域 /exchange/BTCUSDT）全部 `DYNAMIC` 且无 `age`，XFH 反射页虽存在但永不入缓存（3 轮投毒 + 3 轮回读，标记 0 命中）；
4. CORS 不回 `Access-Control-Allow-Origin`（仅同源 Origin 回 ACAO）；Range 请求 206 后干净读仍返回完整 200，未污染分片。

## 证伪条件（换目标时先看这三条）

- (a) 同 URL 二次请求恒 MISS/DYNAMIC 且无 `age` → 无缓存规则，本条不成立；
- (b) 不同 fileId 的 HIT 片 md5 相同 → 跨对象串条，须升级为跨用户泄露；
- (c) HTML 面出现任一 HIT 或 `age>0` → XFH 反射与可缓存共存，缓存投毒前提成立，须升级。

## 常见失败原因

1. **走代理**：该域对平台 mitmproxy 出口 TLS 断连，忘了 `--noproxy '*'` 就是全假阴性。
2. **间隔太短/并发**：age 还没起算，两轮都是 MISS；必须串行 ≥1.05s。
3. **fileId 不存在或已过期**：先确认 200 + 非空 body，再谈缓存。
4. **拿 HTML 面当对照**：HTML 全 DYNAMIC，误以为"没缓存"；必须用同一 file/download 前缀的同一个 URL 做两轮。
5. **只看 cache-control 不看 cf-cache-status**：结论会完全反过来（头写 no-store 但实际被缓存，这正是本条的要点）。