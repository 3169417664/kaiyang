基线（2026-11-20 UTC，经 8788 出口 181.94.232.238）:
GET https://www.kaleoz.com/seller/statistics/customer-reviews/?seller_id=2064657&limit=2&offset=0&reviews_code=all
 -> 200 1255B application/json sha256[:16]=abafd021961136bd (有数据)
GET https://www.kaleoz.com/seller/statistics/seller-sales/?seller_id=6507307&act=info&day=7
 -> 200 112B sha=71c61643f6f97ace {"order_success_rate":"0%","order_success":0,"order_refund":0}
GET https://www.kaleoz.com/seller/statistics/seller-service/?seller_id=6507307&act=info&day=7
 -> 200 194B sha=a0dc19c13c41e4c5 (全 0 统计)

注入矩阵（customer-reviews，全部 200/180B/application/json/sha=8355f94131a07d4f，review_content=[] paging.total=0）:
  seller_id=2064657'
  seller_id=2064657 OR 1=1
  seller_id=2064657 AND 1=2
  seller_id=2064657-1
  seller_id=0x1fdae9
  seller_id=2064657||1=1
  seller_id=2064657&&1=1
  seller_id=2064657 AND 1 LIKE 1
  seller_id=2064657/**/AND/**/1=1
  acme 穿越 /.well-known/acme-challenge/..%2f..%2fseller%2fstatistics%2fcustomer-reviews%2f + seller_id=2064657 AND 1=2 -> 同 180B
判据：布尔真值未返回基线数据集 => 非拼接 SQL；非数字也未按 intval 回退 => 原样字符串/严格校验。

WAF 行为（不代表注入）:
  seller_id=2064657 AND 1=1 -> 200 4092B text/html KALEOZ "Service error! Access denied."
  seller_id=2064657) AND 1=1-- - / AND SLEEP(3) / AND BENCHMARK(...) -> 403 5946B CF Managed Challenge

limit/offset:
  limit=1e9 / -1 / [] / 1,2 / offset=-1 -> 200 56B {"code":400000,"message":"参数错误","success":false} sha=b5fbfdcecad293f6
  limit=99999999999 -> 200 26033B (结果被截为 50 行)
  offset=abc -> 回落为 0（与基线同 sha）

act/day:
  act=info' -> 56B 参数错误; act=info AND SLEEP(3) -> 4092B Access denied
  day=7' / day=1e5 -> 112B 与 day=7 基线同 sha（回退默认窗口）
  day=3650 -> 114B 9 单/16 退款
  day[]=7 / day[]=1 -> 120B sha=296ec90cdbf7ae4c {"order_success_rate":"88.45%","order_success":858,"order_refund":112}（时间窗过滤被丢弃）
结论：三个端点的查询参数均无 SQL 注入；唯一分叉是 day[] 数组参丢弃时间窗，仅返回聚合统计、无 PII。