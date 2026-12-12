#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
hsagamestore · 采购通道 body user_id 归属校验 横向轴判别（负面结论，勿重复走）
实测：2026-11-11，task#175，fact#94551 / fact#94564

判据口径（三发对照 a/b/c）
  a) user_id = 自己 uid + 最小合法体
  b) user_id = 不存在 uid 999999999
  c) 省略 user_id
  判 b 与 a 是否可区分：
    · 出现 403/108B「User ID မကိုက်ညီပါ」(md5=e4d368b5f808) → 归属校验在位，封口该格
    · b 与 a 逐字节相同且落余额门 → 该通道以 token.sub 计价、user_id 被忽略
  决定性反例（本轴唯一的上报条件）：某通道在 ghost uid 下返回「另一账户的金额 / user not found / 不同扣款额」
    → 该通道真解析 body user_id 且无一致性门，按 high 上报

实测结果（全部阴性，零 finding）
  POST /api/social/buy           顶层 user_id   自身 200/55B f1777bed4f67 | ghost 403/108B e4d368b5f808 | 省略 422/170B
                                 真实第三方 uid 5935660758 也落 403/108B 同桶（只触发归属门，零写侧效果）
                                 user_id="0"(字符串) → 200/55B 同自身余额门桶
                                 ⇒ 归属校验在位
  POST /api/payorder/quote       内层 body + 包裹层  四发全 200/365B 1f55fd097833 逐字节同
                                 ⇒ user_id 被完全忽略，shortfall 只跟 token.sub(balance=0) 走
  POST /api/sancay/buy           静态无 user_id；隐式注入 ghost → 与基线 200/120B 00e7a7cf9ceb 同形
                                 （对齐真实 pid=3950/库价 64,100Ks；错位 pid 分支 200/211B 亦同形）
                                 ⇒ user_id 被忽略
  POST /api/steamcis/order       静态无 user_id；隐式注入 ghost → 与基线 200/233B f55a25900a14 同形
                                 ⇒ user_id 被忽略
  POST /api/loaded/buy           静态无 user_id；两发均 200/56B f094e3aabc64「Item မမှန်ပါ」
                                 ⇒ 无用户绑定分支
  POST /api/x2/buy               ghost 与自己 uid 同 154B md5=937dc29d1592（该账号级软闸，见下）
                                 ⇒ user_id 被忽略
  /api/sched、/api/wdp/alt/buy   现役 bundle 静态无 user_id 键（sched 的 target 是交付对象，wdp 只有 pid）

静态 key 集（来自 live /simg/w2/web2.app.90bfd0ba35.js + web2.lazy.14cf9acf25.js）
  /api/sancay/buy        {product_id, price_mmk, item_name, game_name, sku, target, zone}
  /api/loaded/buy        {sku, fields}
  /api/steamcis/order    {login, amount, currency}
  /api/social/buy        {user_id, username, service_id, link, quantity, service_name, provider, currency}
  /api/sched             {mode, sku, item, game, target, zone, qty, delivery, email}
  /api/wdp/alt/buy       {pid}
  /api/payorder/create   FormData{api, body_json, pay_method, slip}；/api/payorder/quote JSON{api, body}

附带发现（不属于本轴，但后续 worker 需要）
  1) /api/buy 的门是「user_id 非空才比对」："" → 200/117B 走 token.sub 计价；"0"/null/"313394324x" → 403/108B。
     不构成对他人 uid 的越权，但说明校验是弱 schema 而非强类型。
  2) /api/payorder/quote 响应回显运营者三个真实收款账号：KPay 09794195735 / WAVE 09760793508 / AYA 09794195735。
  3) uid=313394324 存在账号级软闸（154B「购买权限暂时关闭」，按渠道生效）：
     同一 Bearer 在 /api/social/buy 仍能落到自身余额门，故必须换账号才能复现 x2 侧 117B 余额门基线。

残余未测（未测 ≠ 阴性）
  · /api/payorder/create 真建单层的 multipart body_json 内层 user_id 是否在建单/发货时参与归属
    （需构造 slip 且会真建单；finding#1485 已证 quote 对不一致 product_id 会施加永久业务封禁，风险高于本轴价值）
  · /api/sched 与 /api/wdp/alt/buy 的隐式注入（静态已无键，预算约束未发）