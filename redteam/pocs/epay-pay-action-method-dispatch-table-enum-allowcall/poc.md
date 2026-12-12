# Epay 系 /pay/{action}/{trade_no}/ 方法分发表枚举（四档判据 + 顺序判定）

## 一句话结论

`/pay/{action}/{trade_no}/` 是全站唯一把**方法名是否存在**回显给匿名者的入口。同一单号下四档响应在「字节数 + sha256 + 文案」三维可分：

| 档 | 语义 | 典型响应 |
|---|---|---|
| A | 方法不存在 | 200，`支付插件方法不存在:<name>`，长度 = 模板常数 + 方法名字节数（zzprobe107415→1847B、fetch→1839B、wxpay→1839B、display→1841B、assign→1840B、_empty→1840B、settle→1840B、test→1838B） |
| B | **方法存在但被 allowCall 白名单拦** | 200，**新文案** `支付插件方法<name>不支持调用`；refund→1845B（sha256 77d62ee1…）、query→1844B（sha256 0fe89ac1…） |
| C | 订单不存在 | 200 / 1869B / sha256 df979b86… /「该订单号不存在，请返回来源地重新发起请求！」 |
| D | 未部署（本站定制 404） | 200 / 2020B / sha256 aad9a319…（必须先标定） |

档 B 把「方法分发表」这张未知面钉成已知结构：`refund`、`query` 两个未文档化处理器确实注册在分发表内，只是被 `allowCall` 白名单拒绝调用。

## 前置

- 零账号 / 零 Cookie / 零 Authorization / 零签名 / 零 Referer。
- 通道：`curl -sk --noproxy '*'` 直连（该族站点走平台代理常 TLS EOF 或响应被改写 → 全阴性假结论）；桌面 Chrome UA；串行 ≥1.5s。
- 一个**格式合法的单号**（本例 19 位时间戳型，如 `2026111217081252984`）；优先用自建/自有单，写操作绝不落他人单。
- **先标定档 D 基线**：本族站点对未部署路径一律 200，不能用状态码判"不存在"。

## 复现

```bash
H='https://<pay-host>'
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
C=(--noproxy '*' -sk -m 25 -A "$UA")
TN='<本任务自建单号>'

# 0) 档D 基线（必做）：确认未部署页字节数/哈希稳定
curl "${C[@]}" "$H/admin/" -o /dev/null -w '%{http_code} %{size_download}\n'

# 1) 档A 标定：随机方法名，长度应 = 常数 + 名字长度
curl "${C[@]}" "$H/pay/zzprobe107415/$TN/" | wc -c     # 期望 1847B「支付插件方法不存在:zzprobe107415」

# 2) 档B 主判据：refund / query
curl "${C[@]}" "$H/pay/refund/$TN/" | wc -c            # 期望 1845B「支付插件方法refund不支持调用」
curl "${C[@]}" "$H/pay/query/$TN/"  | wc -c            # 期望 1844B「支付插件方法query不支持调用」

# 3) 顺序判定：伪单号打 refund → 落档C 而非档B
curl "${C[@]}" "$H/pay/refund/2099123123595999999/" | wc -c   # 期望 1869B「该订单号不存在…」

# 4) 大小写变体（同一条白名单，不绕过）
curl "${C[@]}" "$H/pay/Query/$TN/" | wc -c             # 期望 1844B（sha 差异仅来自回显大小写）

# 5) 阳性对照：submit 渲染收银台表单、jspay 302 到 OAuth
curl "${C[@]}" "$H/pay/submit/$TN/" | wc -c            # 期望 3530B（支付宝 RSA2 表单）
curl "${C[@]}" -o /dev/null -D - "$H/pay/jspay/$TN/"    # 期望 302 + Location: openauth.alipay.com?app_id=...

# 6) 销号：ThinkPHP 基类/魔术方法，全部应落档A
for a in fetch display assign _empty; do curl "${C[@]}" "$H/pay/$a/$TN/" | wc -c; done
```

## 判据与顺序

实测分派链：

```
路由解析 → 方法存在性判定（不存在→档A）→ allowCall 白名单（refund/query 在此被拦→档B）
        → 订单查库（伪单→档C）→ 插件分发（pay 落此，1837B「支付插件方法不存在:pay」）
```

- **档 B 成立**：`refund`/`query` 的文案与长度既不等于档 A 也不等于档 C；且伪单号打 `refund` 落档 C ⇒ 白名单判定在订单查库**之前**，两档互不干扰。
- **大小写不绕过**：`Query` 与 `query` 同体积、同一白名单。
- **阴性销号**：`fetch` / `display` / `assign` / `_empty` 全落档 A ⇒ `/pay/` 第二段不是 ThinkPHP 控制器 action，模板渲染型读文件路径在该面不成立。

## 边界与定级

- 仅泄露「分发表中 refund / query 两个处理器存在」与「白名单先于查库」的顺序；**未取得任何访问控制验证调用、未读到订单/商户/资金字段**，不构成可执行支付或退款 → low。
- 单号本身在业务上不是秘密（支付回跳 URL、前端订单页、客服沟通、订单截图均含单号），但本面只回吐方法存在性，不回吐订单数据。

## 失败/误判的常见原因

1. **相信状态码**：未部署路径恒 200；必须用「字节数 + sha256 + 文案」三重判据，并先标定档 D。
2. **走平台代理**：该域常 TLS EOF 或响应被改写 → 必须 `--noproxy '*'` 直连；若改代理后 refund/query 落成档 A 或档 D，说明判读已被中间层污染，结论作废。
3. **用真实单号做顺序判定**：会得档 B（被白名单拦）而非档 C，误判"查库被跳过"。顺序判定必须用**肯定不存在**的单号。
4. **单号位数/格式不对**：可能提前落格式校验分支，返回第四种文案，误判"无分叉"。
5. **跨实现套用顺序结论**：`/pay/pay/` 在本目标恒定 1837B（档 A），订单分叉在 `/pay/return/` 与 `/pay/submit/`（见 kb#28214）；不同 Epay 实现的"查库/分发"先后有差异，按目标实测形态判读。

## 与既有条目的关系

- kb#28214：同站 **订单号存在性** oracle（`/pay/return/` 1869B vs 1833B、`/pay/pay/` 1837B vs 1869B、`/pay/submit/` 3534B vs 1869B）。本条是**方法名维度**，两者互不替代。
- kb#27582 记录的「`/pay/pay/` 未捕获异常把源码拼进错误页」在本实例不适用（grep `<?php` 计数 0）。