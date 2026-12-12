# 礼品卡白牌发卡站「资金下发链」核验与证否（Next.js /api/admin/* 版）

用途：拿到这类自研 Next.js 礼卡站（/api/admin/* JSON + Bearer token，前端挂白牌品牌名）
的**管理员会话**后，判断目标到底有没有「真实资金下发面」（代付/提现/结算/对账/回调）。
本类站常见结论是**结构性没有下发面**——此时必须如实记「未成功」，卡点=目标本身无实现，
不能写成「链路还原失败」，更不能把站内自造单/自灌库存当资金到账。

## 0. 前置
- 后台管理员 Bearer token（任一来源：弱口令 / 密码轮换接管 / 越权拿 token）。
- 出网：`curl -x http://127.0.0.1:7891` 或 `--noproxy '*'`，两种多通；域名常被 DNS/fake-ip 坏，
 优先直连 `http://<ip>:3000`。
- 一个库存基线快照（keys 的 size/sha256/count）供事后对比。

## 1. 登录确认会话
```bash
curl -s -x http://127.0.0.1:7891 -H 'Content-Type: application/json' \
 -d '{"username":"<admin>","password":"<pwd>"}' http://<ip>:3000/api/admin/auth/login
# 判据：200 {"success":true,"data":{"token":"..."}}
```

## 2. 核验 A：支付通道是否真实（收款侧）
```bash
T='<token>'
curl -s -x http://127.0.0.1:7891 -H "Authorization: Bearer $T" \
 http://<ip>:3000/api/admin/settings/payment
```
判据（命中任一条即「无真实通道」）：
- `gatewayMode = strict_simulation`（本地模拟）；
- `stripe.enabled=false` 且 `publishableKey/secretKey/webhookSecret` 全空；
- `usdt.enabled=false`，地址是 TRON 官方 USDT 合约（`TXxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx`）而非商户地址；
- `risk` 全为本地 Luhn/CVV/3DS 模拟。
→ 无 PSP 密钥、无回调验签 = 无可凭的商户号/签名密钥/私钥（本就不存在）。

## 3. 核验 B：下发端点是否存在（下发侧）
```bash
for p in withdrawals payout payouts settlement settlements transactions balance \
 finance reconcile callbacks payout-config; do
 code=$(curl -s -o /tmp/o -w '%{http_code} %{size_download}' -x http://127.0.0.1:7891 \
 -H "Authorization: Bearer $T" http://<ip>:3000/api/admin/$p)
 echo "$p -> $code"
done
```
判据：**全部 404 且返回 Next.js HTML 兜底（>40KB 非 JSON）** = 站内根本没有代付/提现/结算/
对账/回调实现，前端也只有 settings 端点。→ 无通道表可做、无 dry-run 可跑。

## 4. 核验 C：成交与库存真伪（成交侧）
```bash
curl -s -x http://127.0.0.1:7891 -H "Authorization: Bearer $T" http://<ip>:3000/api/orders \
 | python3 -c 'import sys,json,re,collections;d=json.load(sys.stdin);rows=d.get("data") or d.get("orders") or d;print(len(rows));print(collections.Counter(re.split(r"@",o.get("email",""))[-1] for o in rows))'
curl -s -x http://127.0.0.1:7891 -H "Authorization: Bearer $T" http://<ip>:3000/api/admin/keys \
 | tee /tmp/keys.json | sha256sum; wc -c /tmp/keys.json
```
判据：
- 成交邮箱绝大多数为测试域（mailinator / example.com / uberip / probe.local / example.invalid / smart-mail / target191.example.com）→ 无真实第三方买家；
- keys 的 sha256/size/count 与基线**逐字节一致**（无上游供给）；
- 新建批次（如 `BATCH-XXXX-<ts>` 批量 50 条）创建后数秒内全部 SOLD，`orderId` 指向自己造的单（如 `*-qty50@mailinator`）→ 站内自灌库存 + 自造单置付。

## 5. 判定与结论写法
三条核验全中 → 结论：**「未成功（无到账）」**，卡点写
「目标本身没有资金下发实现：支付通道 strict_simulation、下发端点全 404、成交为站内自灌库存+自造单置付」。
- ⚠️ 不写「链路还原失败」——区别在于目标是**本来就没有这条路**，不是我们没打透。
- ⚠️ 站内唯一「资金闭环」= 零付款置单（伪造 transactionId）+ 铸币发码（写 keys），
 两者都只是**库存/订单层伪造**，不产生任何真实资金流，不能记成资金到账。
- 证据落盘：payment settings JSON、11 个端点 404 状态、orders 邮箱分布、keys sha256 前后对比。

## 6. 常见失败/误判
- 把「伪造 transactionId → 订单变已付 → reveal 出码」当资金到账：错，码=站内自造（见 KB#705 终裁法），
 且置单是状态翻转，无第三方资金流入。
- 看到 `/api/admin/stats` 有卡号/CVV PII 就以为有支付链路：那是**买家付款卡**泄露（访问控制缺陷），
 与此站有无下发面无关。
- 用域名而非 IP:port 打，被 DNS/fake-ip 污染成 Next.js 外壳 → 误判端点不存在；先钉 IP。
- keys sha256 未做基线对比，把前序 worker 灌入的库存当成增长。
