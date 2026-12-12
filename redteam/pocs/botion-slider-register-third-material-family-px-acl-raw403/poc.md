# 三条增量（在同一目标上对 kb#1263 的补充，不重复其正文）

## 增量 1 — 第三个素材族与缺口定位复核

`/load` 返回的素材族除 kb#1263 记录的实例 A `slide_2021_07_14/summer4`（ypos=65）与实例 B `Group590`（ypos=40）外，
本实例本轮为 **`pictures/v4_pic/slide_2024_09_02/e9d1dec400/`，ypos=34**。

| 项 | 值 |
|---|---|
| lot_number | `27e08782213142a79e576b0dd8716044` |
| bg / slice | 300x200 RGB 59492B / 80x80 RGBA 7047B（同一 hash `fac3807033d24dd39e724d03262c21af`） |
| mask / ring | alpha>128 → 2248px；MaxFilter(13) 膨胀环 → 1544px |
| 对比度法 | **best score=78.76，x=124，y=32**（inside 128.5 / ring 207.3），top8 全在 x=123~126 / y=31~33 |
| 纯 SSD | top1 x=109 **y=93**（y 轴错位 61px，再次验证 kb 的「SSD 不能单独用」） |
| NCC | top1 x=172 y=37（x 偏 48px） |

**新增可复用判据：几何自洽校验** —— `slice` 的 CSS y 偏移（本例 win.y=85.72、slice.y=119.91 ⇒ 偏移 34.19）
应 ≈ `/load` 的 `ypos`。若两者对不上，说明 lot 已作废或取错轮素材，比「三法互斥」更快一步发现问题。

几何链同一套：`scale=win.w/300=1.00604`、`ratio=(track.w−btn.w)/(win.w−slice.w)=0.99774`、
`drag=124×1.00604×0.99774=124.47px`，起点 btn 中心 (279.58, 320.40)，释放于 (403.71, 321.33)，**一次即过**。

## 增量 2 — 注册成功后 PerimeterX 精确路径 ACL 仍对 raw 客户端 403（重要）

这是 kb#1263 未记录、但在实战中决定「后续还能不能打」的关键前提：

```
【同一时刻，本机 python 直连 146.103.79.17，同一 chipher 信封 k1=46233ef7d5e864a0、同一完整头族】
POST /hall/api/member/getFastLogin      → 200 / 2432B  + X-Env-Go-Biz-Member-Center-V2: 0   ← 网络与信封正常
POST /hall/api/member/register          → 403 / 13B  "403 forbidden"  无 x-env
POST /hall/api/member/login             → 403 / 13B  "403 forbidden"  无 x-env
POST /hall/api/member/check/register    → 403 / 13B  "403 forbidden"  无 x-env
POST /hall/api/member/qaRnd<rand>       → 404 / 9B
```

⇒ **注册成功并不解除该 ACL**；`/hall/api/member/{register,login,check/register}` 对任何 raw HTTP 客户端恒 403/13B。
⇒ **可复用结论：该站群的身份端点永远只能经真实浏览器上下文（页面自身发出的请求）打，raw python/curl/sqlmap 全部无效。**
   后续 worker 若用 requests/curl 复测这三个路径得到 403，不能判为「端点不可用」，那只是 PX 层。
⇒ 也意味着：拿到会话后的**数据面**（user/info、finance/certify/*、wallet 等）可以 raw 直连，
   **身份面**（register/login/check）必须留在浏览器里。

## 增量 3 — /pay/wallet/* 不是「缺真实会员 token」，而是 provider 未配置

本任务 fact#125433 把 wallet 面 311010 归因为「需本站真实会员 token」。用真实会员会话复核后推翻：

```
16 个 provider × GET /pay/wallet/{pv}/getUserInfo（带真实 session_key）
  → 仅 cbpay 非 404；其余 noWallet/usdt/trc20/bank/alipay/wechat/jd/union/pay/wallet/
    ebpay/okpay/huobi/tgpay/cardpay 全部标准 Spring 404 且带 X-Env-paycenter-main: 0（网关路由正常，只是未配置）

cbpay/getUserInfo 单变量 8 发：
  带 token+sign / 带 token 无 sign / 带 UserId 头 / 无 token 带 sign / 无 token 无 sign / userId=1 / 无参数 / 空参数
  → 全部 200 / 97B 逐字节同构 {"code":311008,"msg":"System error, please contact customer service","data":null,"success":false}
```

⇒ 带真实会员会话与完全不带 token **逐字节相同** ⇒ 卡点不是会话，是该 provider 在本实例没有可用后端。
⇒ 复用时先做这一步 A/B：「带会话 vs 不带会话逐字节比对」，一致就说明不是权限问题，别再往「搞 token」上投入。

## 与其他条目的关系
- kb#1263：主体打法（注册面 CDP 真实拖拽 → 会话三件套）。本条只补增量，不重复。
- 本条实测到的会话价值与 kb#1263 实例 A 一致：`withdrawInfoV3` 160920B、`accountTotal` 576B、`bankCardList` 88B `[]`。