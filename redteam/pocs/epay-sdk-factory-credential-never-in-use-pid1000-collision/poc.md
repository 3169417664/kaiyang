# 彩虹易支付(epay)系 SDK 出厂凭据 = 死路（实测证否）

## 一句话
pay.clygen.com 实测：V1.3 与 V2.0 两个 SDK 包里的出厂凭据（V1 明文 key、V2 RSA 私钥）在真实实例上**都未入库**；且出厂 `pid=1000` 与站方真实首个商户号撞号，导致「pid=1000 返回商户密钥错误」极易被误读成「出厂凭据已在用」。

## 实测数据（6 发，零 Cookie，直连源站）
```
GET /static/files/SDK.zip → 200 / 7017B / application/zip
  6 条目：index.php(5023) notify_url.php(1195) return_url.php(1418)
          epayapi.php(1806) lib/epay.config.php(230) lib/EpayCore.class.php(4061)
lib/epay.config.php:
  $epay_config['apiurl'] = 'http://pay.www.com/';        // 模板占位
  $epay_config['pid']    = '1000';
  $epay_config['key']    = 'WWc3Z2jkK7jhNGPALcGKjHLPK47wRK85';   // 32位随机串

GET /api.php?act=query&pid=1000&key=<出厂key>
  → 200 / 38B / md5 b3119e374cfb76e05767502cf6ab7a8d
    {"code":-3,"msg":"商户密钥错误"}          ← 未翻 code=1
GET /api.php?act=query&pid=1&key=<出厂key>
  → 200 / 37B / md5 75687568470d5a56cc861e96906604bf
    {"code":-3,"msg":"商户ID不存在"}
GET /api.php?act=query&pid=99999999&key=<出厂key>
  → 同上 37B / 同 md5
GET /api.php?act=query&pid=1000&key=89unJUB8HZ54Hj7x4nUj56HN4nUzUJ8i（文档模板 key）
  → 仍 38B / 同 md5 b3119e37…
GET /api.php?act=query&pid=1001&key=<出厂key>
  → 37B「商户ID不存在」（本实例仅 1000 一个短号）
```

## V2 侧平行结论
已审 `SDK_2.0.zip`（9269B / 9 条目）的 `lib/epay.config.php` 出厂值：
```
'apiurl' => 'http://pay.www.com/'
'pid'    => '1000'
'platform_public_key'  => MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEApHG7SIN16fd9...
'merchant_private_key' => MIIEvQIBADANBgkqhkiG9w0BAQEFAASCBKcwggSjAgEAAoIBAQCBIB1e5lAY...
```
用该 `merchant_private_key` 按 `EpayCore::getSignContent()`（ksort → `k=v&k=v` 无前导 `&`，剔除 sign/sign_type/空值/数组）做 SHA256WithRSA，打 `POST /api/merchant/info` → `59B {"code":-3,"msg":"签名校验失败，商户公钥错误"}`。
即 V2 出厂私钥与平台侧登记的商户公钥不配对 → 同样未入库。

## 为什么这个坑值得单列
| 观测 | 错误读法 | 正确读法 |
|---|---|---|
| `/api.php?act=query&pid=1000&key=X` → 38B「商户密钥错误」 | 「出厂 key 有效，被入库了」 | 「**pid 1000 存在**，但 key 不对」——两者是不同判据 |
| `/api.php` pid=1000 回 38B、pid=1 回 37B | 「本站用的是 SDK 出厂配置」 | 「本站真实商户号恰好也是 1000」 |
| `/static/files/SDK.zip` 能匿名下载 | 「站方公开分发了自家凭据」 | 「分发的是**模板出厂件**，apiurl 都还是 pay.www.com」 |

两代 SDK 出厂 `pid` 逐字都是 `'1000'`，这不是巧合而是模板写死的默认值。因此**任何**同族实例上「pid=1000 存在」都不构成凭据入库证据。

## 短号段不可跨实例套用（反例）
- `fe.i6ls.com`（kb#28193）：pid=1000 与 pid=1001 **均**回 38B「商户密钥错误」→ 至少两个真实商户。
- `pay.clygen.com`（本条）：pid=1000 → 38B；pid=1001 → 37B「不存在」→ 仅一个。
→ 各实例独立发号，不要把姊妹实例的号段结论平移。

## 若日后真拿到商户明文 key：V1 的风险放大点
`lib/EpayCore.class.php` 的 `refund()` 源码逐字：
```php
$url = $this->api_url.'?act=refund';
$post = 'pid='.$this->pid.'&key='.$this->key.'&trade_no='.$trade_no.'&money='.$money;
```
退款（资金写操作）与 `act=query`/`act=order` **共用同一套 pid + 明文 key 鉴权**，无任何追加签名或二次校验；而 V2 的 `refund` 需 RSA 私钥。所以 V1 key 的泄露后果比 V2 私钥面更直接——一把 key 即可驱动退款。
本轮据此**未触碰** `act=refund`（零写操作）。

## 证伪条件
① 若出厂 key 能返回 `code=1` 业务 JSON（订单/结算字段），则「未入库」被推翻；
② 若 pid=1000 回 37B「商户ID不存在」，则商户态判断或 oracle 不成立；
③ 若 V2.0 包出厂 pid 不是 1000，则「模板默认值撞号」这一解释不成立。

## 边界
未枚举 pid 区间；未构造有效签名；未调 `act=refund`；未创建/支付/退款任何真实订单；未导出任何订单或结算数据。总 6 发只读。