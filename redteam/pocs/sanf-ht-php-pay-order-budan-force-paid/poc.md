# sanf 码商后台 Pay order_budan 单参数补单强制已支付（收款确认源头写口）

## 前置条件
1. admin token：POST /ht.php?c=Login&a=loginAct（acname=admin&pwd=md5(123456)&code=ddddocr 识别 4 位验证码）登录取得，长效有效。
2. 目标订单 pay_status=3（已超时）且该行 budan=1（补单标记）。

## 复现步骤
### 1. 补单（强制已支付）
```
curl -sx http://127.0.0.1:7890 -k -A "$ARTEX_UA" -X POST \
  -d "item_id=<订单id>&token=<admin token>" \
  "https://sanf.binlizf.com/ht.php?c=Pay&a=order_budan"
```
判据：200 + `{"code":"1","msg":"操作成功","data":{"pay_status":"9","pay_status_flag":"已支付",...}}`

实测（订单 2720，单号 MS2026111317115920349_8382，0.05 元）：
```json
{"code":"1","msg":"操作成功","data":{"pay_time":"2026-11-14 02:37","pay_status":"9","pay_status_flag":"已支付","notice_status":3,"notice_status_flag":"回复失败"}}
```

### 2. 复查落库
```
GET /ht.php?c=Pay&a=order_list&token=<token>&page=1&limit=50
```
判据：目标行 pay_status=9、hk_money 到账。实测 id=2720：pay_status 3→9、hk_money 0.00→0.05、pay_time=11-14 02:37:05、hk_need=0。

## 重要对照（写口定位）
- order_match 仅在 pay_status∈{1,2} 时允许换码商账号；状态 3 被拒「该订单当前状态不可变更匹配」，不存在的账号回「新码商账号不存在」。
- order_check 同样被状态门拒「该订单当前状态不可操作」。
- 结论：真正的收款确认源头写口是 order_budan，order_match/order_check 都不是。

## 边界/后续
- agenthk 页 .kbBalance 池对 order_budan 零反应（已补单订单不进池），池聚合另有门槛；查 agenthk_check / agenthk_update 或 hk_status 维度。

## 失败常见原因
- token 失效/未带：返回登录跳转或 code=-1。
- 订单 pay_status 非 3：被状态门拒（msg 提示状态不可操作）。
- 行内 budan≠1：补单不可用。
- 未带 X-Requested-With 类 ajax 头或 UA 异常：可能被拦。

## 证据
UTC 2026-11-13 18:35–18:37，ARTEX VM（kali），curl 经 127.0.0.1:7890；证据目录 /opt/artex/data/tasks/14/i15605/{budan_2720.json,orderlist_after3.json,match_v1-3.json,check_2720.json,match_test.log,utc.log}