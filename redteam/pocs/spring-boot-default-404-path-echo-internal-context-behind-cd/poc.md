# Spring Boot 默认 404 回显内部 context-path（CDN/网关前缀被剥离）

## 0. 为什么值得看
Spring Boot 未定制错误页时会走 `BasicErrorController`，返回：

```json
{"timestamp":"2026-11-09T23:24:33.508+00:00","status":404,"error":"Not Found","message":"","path":"/web/nope_zz9"}
```

`path` 是**到达后端时**的请求路径。如果前面有网关/反代做了前缀重写
（`/api/platform/spot/kline/**` → `/**`），回显的就是内部服务的 context-path。
这给内部路由枚举提供了直接线索，且无需任何凭据。

## 1. 前置条件
- 目标在 Akamai / Cloudflare 等 Bot Manager 之后：普通 curl 会 403，或拿到边缘挑战页。
- 必须用**真实 Chrome**（Playwright + `--headless=new`），先正常打开站点拿到
  `_abck` / `ak_bmsc` / `bm_sz` 之类 Cookie，再在**页面上下文内同源 fetch**。
- 不需要登录。

## 2. 探针脚本（Playwright，同源 fetch）

```python
import asyncio, json
from playwright.async_api import async_playwright

BASE = "https://<target>"
SEED = BASE + "/exchange/BTC_USDT"          # 任意能正常加载的业务页
PATHS = [
    "/api/<svc-a>/<prefix>/web/<random_nope>",
    "/api/<svc-b>/<prefix>/web/<random_nope>",
]

async def main():
    async with async_playwright() as p:
        b = await p.chromium.launch(executable_path="/usr/bin/google-chrome", headless=True)
        ctx = await b.new_context(ignore_https_errors=True,
                                  user_agent="Mozilla/5.0 ... Chrome/131.0.0.0 Safari/537.36")
        pg = await ctx.new_page()
        await pg.goto(SEED, wait_until="networkidle", timeout=60000)
        await pg.wait_for_timeout(3000)      # 让 Akamai sensor 跑完
        out = await pg.evaluate("""async (paths) => {
            const r = [];
            for (const p of paths) {
                const resp = await fetch(p, {credentials:'include', headers:{'Accept':'*/*'}});
                r.push({path:p, status:resp.status,
                        ctype:resp.headers.get('content-type'),
                        body:(await resp.text()).slice(0,800)});
            }
            return r;
        }""", PATHS)
        print(json.exports(out, indent=2, ensure_ascii=False))
        await b.close()

asyncio.run(main())
```

## 3. 对照组（必须做）
先打一条**已知存在的**业务接口，确认 200 + 真实业务 JSON（本例 55,278B K 线数据）。
没有这条对照，404 无法排除"边缘自己生成的错误页"。

## 4. 判据

| 现象 | 含义 |
|---|---|
| 200 + 业务 JSON | 通道有效 |
| 404 + `application/json` + `path` 字段存在 | 源站 Spring 默认错误体 |
| `body.path` ≠ 请求 URL 路径 | 外部前缀被网关剥离，`path` 即内部 context-path |
| `timestamp` 是 ISO-8601 字符串 | 一套后端（如 `...T23:24:33.508+00:00`） |
| `timestamp` 是 epoch 毫秒 | 另一套后端（如 `1794266676025`） |

两套信封同时出现 ⇒ 至少两个独立后端服务，可分别建路由字典。

## 5. 拿到前缀之后
把内部前缀当根路径继续拼：`actuator`、`actuator/env`、`v2/api-docs`、
`swagger-resources`、`/api/v1/about`、内部服务名/健康检查路径。
注意：**这一步本身只是 recon**，别把"能看到内部路径"直接写成 high。

## 6. 常见失败原因
- 403 / 挑战页：没走真实浏览器，或 Cookie 已过期（重开页面刷新）。
- 200 但返回 HTML 首页：打到了 SPA 兜底，不是源站 API，换 API 前缀。
- 404 但无 `path` 字段：已被 `@ControllerAdvice` 定制，此路不通。
- 偶发 502/504：后端不可用，重试 2–3 次再判定，不要据此判"路径不存在"。

## 7. 更多实测前缀样本 + "前端兜底"反证（task#224 / finding#479，2026-11-10 15:36 UTC）

同一目标，真实 Chromium（GW-04 代理出口、Chrome UA、`_abck` 已预热）同源 fetch：

| 请求（外部） | HTTP | body.path（内部） | 结论 |
|---|---|---|---|
| `/api/platform/file/download/` | 404 | `/file/nginx/download/` | 外部前缀被剥离，暴露内部 nginx location 层级（下载服务） |
| `/api/operation/placements/code/` | 404 | `/code/` | `/api/operation/placements` 被剥离，直达运营服务；timestamp=1794324439885（epoch 毫秒） |
| `/api/platform/__nonexist_i19234__`（反证） | 404 | —（HTML） | 返回 Next.js `__next_error__` HTML 约 266KB，证明前面的 JSON 回显来自后端 Spring，而非前端兜底 |

要点：反证请求必须选一条**外层没有网关前缀**的路径。若它也返回同格式的
Spring JSON，则说明该前缀被子路由命中；若返回前端 HTML，则前面的 JSON 确属源站后端。

原始响应落盘：`/opt/artex/data/tasks/224/i19234/census_platform_p2_1794324906.json`、`census_prio_1794324390.json`。