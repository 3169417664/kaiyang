# 结论
- 源站 200 缺 X-Frame-Options / CSP frame-ancestors ≠ 可点击劫持。
- 必须实测「iframe 上下文实际收到的文档响应」，而非顶层 curl 响应。

# 实测矩阵（dexscreener.com，2026-11-20）
| 路由 | 顶层 200 响应头 | 第三方 iframe 实际结果 |
|---|---|---|
| apex / 与 /{chain}/{pair} | 无 XFO、无 CSP | 403 cf-mitigated:challenge + XFO:SAMEORIGIN → chrome-error |
| apex /{pair}?embed=1&theme=dark | 无 XFO、无 CSP | 200 真载入；但 Watchlist/Alerts 弹 "This feature is only available on dexscreener.com"，Boost 无反应 |
| marketplace.dexscreener.com | 无 XFO、无 CSP、无 framebuster | 200 真载入；跨站 frame Cookie 仅 SameSite=None（Lax 被丢）；顶层读 frame SecurityError；仅 Google 登录 |
| cms.dexscreener.com | 302 → Access | Access 登录页 XFO:DENY + frame-ancestors 'none' |
| cdn /fetch 回显 HTML | 无 XFO | 200 text/html 且执行（#14892），但同站 frame apex 仍被 403 挑战 |

# 测试要点
1. headful Chromium + xvfb，第三方 verifier origin 起 iframe，记录 document response(status/xfo/cf-mitigated) 与 frame 最终 URL。
2. 同站变体（用 cdn /fetch 承载 verifier HTML）复测，排除「跨站才会被挑战」的假设。
3. 检查 cookie：跨站 frame 只发 SameSite=None；Lax 会话 cookie 不会进入 frame。
4. 检查 localStorage/IndexedDB 分区：本环境 Chromium 未分区（顶层写入的 marker 在 frame 内可读），但跨源顶层仍无法读取 frame。
5. 点击穿透 demo：用 frame 内元素 bbox + iframe offset 在顶层 mouse.click，看 frame 反应（即可证明 UI redressing 可行），再判断动作是否敏感、结果是否可被攻击者观测。
6. ?embed 路由常绕过挑战，但应用往往对敏感功能做 embed gating，需逐控件点击验证。