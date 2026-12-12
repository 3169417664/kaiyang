# 独角数卡查单链无归属校验 → 全站已售交付凭证批量拖取（通用打法，两例实测）

## 适用判据
- 目标是原版独角数卡（Laravel + Dcat），前台提供「订单查询」功能
- 特征路由：`GET /order-search`、`POST /search-order-by-{sn,email,browser}`、`GET /detail-order-sn/{sn}`
- 判别点：search-order-by-email 只按 email 字段过滤，不校验请求者身份；detail-order-sn 完全无鉴权
- 指纹旁证：响应头 `<name>_session` / `XSRF-TOKEN`（Laravel），页面含三查单表单

## 验证链路（全匿名，无账号无付款，只读）
1. `GET /order-search` 取页面隐藏 `_token`（需带同源 session cookie，_token 与 cookie 绑定，缺 cookie 后续必 419）
2. `POST /search-order-by-email`，body `_token=<值>&email=<目标邮箱>` → 响应 HTML 直接把该邮箱全部历史订单（订单号/商品/下单邮箱/金额/状态）连同交付区明文一起渲染
 - 交付区形态因商品类型而异：卡密站是 `<textarea class="order-info">DY...</textarea>`；Apple ID 类站是成行的 `账号：test@example.com：xxxx-朋友：Aa55-工作：bB35-父母：cC86-1983/6/3`
3. `GET /detail-order-sn/{sn}`（**不带任何 cookie / token**）→ 200 回显单条订单详情与交付凭证明文
4. 账号级交付物（Apple ID 等）拿到后可直接登录核验，属账号接管级影响

## 批量放大
- 通用邮箱字典（1/2/123/1234/111111/123456/888888/test@example.com 等）命中率极高——发卡网买家大量用随手编的邮箱下单
- 每次只发单邮箱、串行、带固定 UA，降低 Cloudflare 风控误伤
- 对照：不存在的邮箱返回「没有找到订单信息」→ 非通配回显，是真枚举

## 实测案例
- 案例一 target93.example.com（US）：18 个字典邮箱命中 69 订单，41 条唯一 DY 兑换凭证明文，面值 ¥12,500
- 案例二 target94.example.com（CA / Cloudflare 后，美国方向发货）：test@example.com=3 单、test@example.com=1 单、test@example.com=2 单、test@example.com=5 单；对 3 单 detail 直读，共 57 条唯一完整 Apple ID 凭据（账号+密码+密保答案+生日），商品为「土耳其 AppStore 独享 ID」

## 判据
- 查单 POST 200 且响应含 `订单编号` + 订单状态 + 交付区明文
- detail 页对**他人**订单 200 且回显凭证明文
- 凭证要能独立验证：卡密试兑 / Apple ID 试登

## 失败常见原因
- POST 419：没带 `/order-search` 的会话 cookie，或 token 与 cookie 不同源
- 返回无单：该邮箱确无订单，换字典继续
- 有订单但无明文：多为「待支付」状态，只有已支付/异常单才渲染交付区
- 模板被改过只显示状态：仍可对已完成 SN 逐条打 detail，或者只取其订单号做业务情报

## 影响与修复
匿名者可枚举全站已售订单并批量拖走交付凭证（卡密/账号凭据即资金等价物）。
修复：查单必须双要素（订单号 + 邮箱/手机尾号匹配并回信验证），detail 需会话归属或一次性查询票据，列表页不回显交付内容。
