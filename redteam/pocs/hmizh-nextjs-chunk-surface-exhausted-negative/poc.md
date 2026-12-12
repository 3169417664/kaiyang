# hmizh.com 前端 chunk 面阴性收口（复现手册）

## 0. 结论
- 全量 chunk 面 = **12 个 JS + 1 个 CSS，716KB**，buildId `EpBktJ_oQFF6YdN15w15a`。
- `_ssgManifest.js` 只有 `["/[...slug]"]` 一条 ⇒ 站点只剩 catch-all 一个动态段，**页面级 chunk 已尽**。
- 前端实际调用 API **全集仅 3 条**：`POST /api/orders`、`GET /api/orders/{id}?email=`、`POST /api/coupons/validate`。
- **硬编码凭据清单为空**：无 Supabase URL/anon/service_role、无 JWT(eyJ)、无 Sentry DSN、无 sk-/AIza、无管理口令字面量。

## 1. chunk 清单怎么收齐（关键：别只抓 404 页）
```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'
H=https://hmizh.com
# 站点地图：从多页面 HTML 汇总，而不是只看一条 404
for p in / /recharge /plus-price "/purchase?plan=go" /order /purchase_credits; do
  curl -sS -k --noproxy '*' -A "$UA" "$H$p" -o "page.html"
  grep -oE '/_next/static/(chunks|css)/[A-Za-z0-9._~/-]+\.(js|css)' page.html
done | sort -u
# buildId 从 __next_f RSC payload 的 "b":"..." 取，再验清单
curl -sS -k --noproxy '*' -A "$UA" "$H/_next/static/<buildId>/_ssgManifest.js"
```
注意 `webpack-*.js` 里 `r.u=e=>{}` 是空的（动态映射被内联），所以**从 runtime 抽不到 chunk 映射表**，必须靠多页面 HTML + catch-all chunk 交叉收齐。

## 2. grep 实测结果（12 个 JS 全量）
| 关键词 | 命中 | 说明 |
|---|---|---|
| issue-cdk / admin / SUPABASE / service_role / eyJ / SENTRY | **0** | 零命中 |
| password | 21 | 全部 core-js URL 解析器噪声（`s.username=...,s.password=...`） |
| anon | 50 | 全部 Next `canonicalUrl` 噪声 |

全量 `/api/` 字面量只有 3 条，`fetch(` 调用点只有 `/api/orders`×2 与 `/api/coupons/validate`×1。

## 3. 在线差集判态（零凭据、只读、串行 ≥3s）
| 路由 | 结果 | 读法 |
|---|---|---|
| GET `/api/zz-notexist-*` | 404 text/html | Next 基线 |
| `/api/cdk`、`/api/redeem`、`/api/users`（GET+空体POST） | **404 Next** | 路由不存在，读面差集为空 |
| POST `/api/orders` `{}` | 400 `{"success":false,"message":"请输入正确的邮箱地址"}` | 业务层 |
| POST `/api/coupons/validate` `{}` | 400 `{"success":false,"message":"请输入优惠码并选择套餐"}` | 业务层 |
| GET `/api/orders/{uuid}?email=` | **404 JSON `{"success":false,"message":"订单不存在"}`** | 业务层判态；订单读面存在但需 orderId+email 双参数 |
| GET `/api/payment/notify` | 400 text/plain `fail` | 业务层 |
| GET `/api/payment/return` | 307 | 跳转 |
| POST `/api/payment/create` `{}` | 400 `{"success":false,"message":"请选择支付方式，或检查网站公网地址配置"}` | 业务层 |
| POST `/api/admin` `{}` | **403 text/html 548B nginx** | 前置拦截（路径级，`/api/admin/`、`/api//admin`、`/api/%61dmin`、`/api/admin/../admin` 全 403；`/api/Admin` 404） |
| POST `/api/admin/issue-cdk` | **503 nginx 592B / time_total 0.548s** | 全方法（POST/GET/OPTIONS/换 CT）皆 503，无后端排队时延 ⇒ 未进应用层 |

## 4. 重要口径变化（会误伤旧判据）
`/api/admin` 昨日（2026-11-11 19:43:57，traffic `1794426237-4863`）空口令请求返回 **401 application/json「管理密码不正确」**（进应用层）；今日同形态返回 **403 nginx 原生页**（未进应用层）。⇒ 凭 kb#27791 记录的 admin 口令闸门已前置化，**硬编码口令只读校验在这条路径上不可执行**，且 403 不等于「口令错」。

## 5. 域外线索（未追，交规划者）
- `/admin` 现 302 → `https://qq666.cc.cd/admin`：后台已迁出本站，这解释了 issue-cdk/admin 在当前 chunk 里 0 命中。
- `hamizhi.cc.cd`：按钮 href，文案「前往自主兑换站 / 请前往兑换站输入卡密完成激活」——**卡密真实核销域**；本站 `/redeem` 是 404 空壳。目标④兑换凭证库的下一跳应在此域。
- `upclaude.com`、`cdn.getgpt.pro`、`work.weixin.qq.com/ca/cawcde79046e43fa0b`、gtag `AW-18550653169`。

## 6. 证伪条件
若任一 chunk 出现未列于此的 `/api/` 路径、或差集路由返回业务 JSON、或 grep 出现 Supabase key/JWT/管理口令 → 本阴性结论不成立。三轮实测未出现反例。