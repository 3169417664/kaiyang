## 结论
acg-faka 3.1.0 用户端（/user/api/*）与共享端（/shared/*）中，凡是按 commodityId 列卡的 action 都把返回字段写死为 ['id','draft']，**不含 secret**；因此「绕开 draft_status==1 闸门即可读出未售兑换凭证」的假设在 3.1.0 代码层不成立——闸门后也没有卡密字段。

## 关键代码位置（commit 18eea9bc59d2fd57a439f4bb373aa7d303f3da8a）
- app/Controller/User/Api/Index.php:391 card()
  - commodity.status!=1 → 「该商品暂未上架」；commodity.draft_status!=1 → 「该商品不支持预选」
  - map 固定 equal-commodity_id + equal-status=0（+equal-race）
  - Index.php:429 `setField(['id','draft'])` → 响应体只有卡 id 与 draft 预选文本
- app/Controller/Shared/Commodity.php:335 draftCard()：同上闸门 + Commodity.php:369 同一字段白名单
- app/Controller/User/Api/Card.php data/export（Interceptor [Waf,UserSession,Business]）：map=$_POST/$_GET 但服务端强制 `equal-owner=$user->id`，只回本人卡；export 才拼 secret
- app/Controller/User/Api/Index.php:556 secret()：POST orderId(=trade_no)+password，要求 order.status==1（已支付），可选订单密码 → 全站唯一回吐兑换凭证正文的半免鉴权入口，缺的是有效 18 位 trade_no
- User/Personal::secretDownload()、Shared/Commodity::query()：本人订单 id / 本人 owner
- Admin/Api/Card.php：全部在后台会话后
- app/Service/Impl/QueryService.php:43：3.1.0 无列白名单，接受任意 equal-/search-/betweenStart-/betweenEnd-/middle- 过滤键（后续版本才加 setFilterColumns），但用户端读卡控制器都服务端锁定 owner/commodity，且列名经 Eloquent 反引号包裹，无跨租户读取与列名注入

## 判读口径 / 复用建议
1. 遇到 acg-faka 系目标想拿「未售库存卡密」，别在 card()/draftCard() 闸门上做参数变形（数组/重复参数/类型混淆）：字段白名单决定绕了也没 secret。
2. 唯一代码级取密路径是 `POST /user/api/index/secret {orderId=trade_no,password}`（或 /shared/commodity/query），瓶颈是拿到 status=1 的有效 trade_no，方向应转为 trade_no 预测/泄露。
3. 只有命中 draft_status=1 的商品才会走 card()，但返回仍只有 id+draft（draft 是预选文本，可能是账号类商品的敏感内容，别当卡密收集）。

## 验证证据
2026-11-12 于 pgid.club 家族任务（源站 72.18.214.156，hh/apple/kk/xundabaihuo/shop，版本串 `3.1.0修改版.recharge-limit-20260817`）零目标流量取上游 3.1.0 源码本地审计；线上既有实测（card() 对 draft_status=0 商品一律回「该商品不支持预选」）与代码完全一致。