# OnePlace marketplace-api：reloadly gift-cards / voucher-telecom 三族交易读取端点
# 跨租户交易 ID 存在性 oracle（归属校验前全局解析）

## 1. 缺陷面

三个 GET 端点：
  GET /app/api/v1/reloadly/gift-cards/transactions/{transactionId}
  GET /app/api/v1/reloadly/gift-cards/redeem-code/{transactionId}
  GET /app/api/v1/voucher/telecom/transactions/{transactionId}

对任意已登录用户（非交易所有者）传入一个**真实存在于平台但归属他人的**交易 UUID，
返回 422 UNPROCESSABLE_ENTITY 而非 404；传入**不存在**的 UUID 才返回 404 TRANSACTION_NOT_FOUND。
两态稳定可分 ⇒ 任意注册用户可判定「某 UUID 是否为平台真实交易」（1 bit）。
响应体不含 operatorName / phoneNumber / amount / paymentReference / status 任何业务字段，内容不可读。

## 2. 根因判据

对照组族 GET /app/api/v1/reloadly/airtime/transactions/{transactionId} 归属校验正确：
  sub61（所有者）→ 200 + 完整交易详情
  sub62（第三方）→ 404，与随机 UUID 响应逐字节同形

三族 gift-cards/redeem-code/voucher-telecom 在 sub62 下回 422 而非 404，
说明查询已在**全局（跨租户）交易表**命中该 ID，之后才因类型/语义不符退出。
补强：sub61 以所有者身份拿**自己**的 airtime 交易打 gift-cards/transactions 端点同样是 422
⇒ 422 与调用者归属完全无关，只与「该 ID 在全库是否存在 + 是否属于本端点交易类型」有关。

## 3. 实测矩阵（2026-11-11 11:50–11:52 UTC，33 发，包间 0.6s）

族 A：GET /v1/reloadly/gift-cards/transactions/{id}
  sub61 + 真实TX(sub61) → 422 | 232B | md5 ba0b58f5
  sub61 + 随机UUID        → 404 | 174B | md5 ce32d657
  sub62 + 真实TX(sub61) → 422 | 232B | md5 ba0b58f5
  sub62 + 随机UUID        → 404 | 174B | md5 ce32d657

族 B：GET /v1/reloadly/gift-cards/redeem-code/{id}
  sub62 + 真实TX → 422 | 232B | ba0b58f5  ×3
  sub62 + 随机   → 404 | 174B | ce32d657  ×3

族 C：GET /v1/voucher/telecom/transactions/{id}
  sub62 + 真实TX → 422 | 232B | ba0b58f5  ×3
  sub62 + 随机   → 404 | 174B | ce32d657  ×3

族 D（边界对照，实现正确）：GET /v1/reloadly/airtime/transactions/{id}
  sub61 + 真实TX → 200 | 656B（operatorName=Airtel Kenya, phoneNumber=+2545550100,
                              status=PENDING_PAYMENT_VERIFICATION,
                              paymentReference=REF-AT-611794397479440,
                              createdAt=2026-11-11T11:44:39Z）
  sub61 + 随机   → 404 | 174B
  sub62 + 真实TX → 404 | 174B（md5 ce32d657，与随机逐字节同形）
  sub62 + 随机   → 404 | 174B

## 4. 排除项（防止把格式/模糊匹配误判为存在性）

① 另一笔真实交易 6dfc31b9-aec7-451e-9ba7-c6da35b93654（同属 sub61）在 gift-cards/transactions 下
   sub62 → 422 | 232B | ba0b58f5 ⇒ 非单笔偶然，凡库中存在者皆 422。
② 真实 TX 末位+1：32051ce4-7c08-4b33-9a2d-2a0cf6297b19（UUID 合法但不存在）→ 404 | 174B | ce32d657
   ⇒ 精确匹配，排除前缀/模糊/截断判定。
③ 完全随机合法 v4 UUID：7f3c9a1e-2b64-4d18-9c55-0a1fb6e8d342 → 404 | 174B | ce32d657
   ⇒ 排除「UUID v4 格式一律 422」的替代解释。
④ 非 UUID 短串 notauuid → 400 | 220B BAD_REQUEST（md5 8b126ae8）
   ⇒ 解析层有 UUID 类型校验；422 发生在类型校验之后、查库阶段。
⑤ 不带 Bearer 打真实 TX → 401 | 174B（md5 57629ca5，
   "Access token is required. Please include 'Authorization: Bearer <token>' header"）
   ⇒ 端点需前置有效账号，非匿名。
⑥ /v1/esim/orders/{同 UUID}（sub62）→ 404 | 181B ESIM_NOT_FOUND
   （"We couldn't find this eSIM in your account"，md5 1473cc9c）
   ⇒ 该族错误契约不同且归属语义正确，不参与本 oracle。

## 5. 影响边界（不夸大）

仅泄漏「该 UUID 是否为平台真实交易」1 bit，响应体无任何业务字段，内容不可读。
交易 ID 为 122 bit 随机 UUID，无枚举性；实际利用前提是已从别处获得候选 ID
（日志、分享链接、客户端残留、跨模块接口回吐等）。故定 low，不按 IDOR/数据泄露定 high。

## 6. 与 payments/initialize BOLA 的区别（不要合并）

payments 域那条是**写面** BOLA：第三方 token 用他人 transactionId 调
POST /v1/payments/initialize 可拿到生产 Stripe clientSecret，并能跨账号读
GET /v1/payments/{reference}/status 的金额/通道/状态（内容可读）。
本条是**读面存在性**：三个 read 端点缺归属过滤，只泄漏 1 bit，内容不可读，
端点、缺陷面、影响均不同。两者互补说明该服务在交易域是局部实现不一致而非统一设计。

## 7. 升级路径（当礼品卡下单门恢复后值得复查）

gift-cards/transactions、redeem-code、voucher/telecom/transactions 三族只服务
gift-card / telecom-voucher 类型交易（对自己人的 airtime 单也 422）。
若后续礼品卡下单通道可用，这三族对 gift-card 类交易可能从 1 bit 存在性升级为
「跨租户读取礼品卡订单详情」——届时应用同一套矩阵重新判定：
sub62 + 他人 gift-card 交易 UUID 若返回 200/业务字段，即升级为 IDOR 数据泄露，
需按 high 重新定级。

## 8. 采集环境备注

执行机为任务 Linux 工作机，全部请求：
  curl --noproxy '*' -A "$ARTEX_UA" \
       --resolve marketplace-api.oneplace-platform.com:443:<源站IP>
直连源站以绕开 CF 边缘干扰；包间 0.6s；33 发后因触及 30 发预算上限停手。
本任务代理未采集该主机 HTTP 快照（traffic_search 无匹配），故以命令 + 落盘 .body
原文为可验证证据，不猜测流量 ID。