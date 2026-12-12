结论：零鉴权发票写接口的 5 个可控字段全部参数化，且 pydantic v2 + 业务校验把注入面封死。

字段约束：
- title: 2..100 字（101→422 string_too_long；1→400 发票抬头要在 2 到 100 个字之间）
- tax_no: ≤32，必须 15/17/18/20 位数字（否则 400 企业抬头要填 15、17、18 或 20 位纳税人识别号）
- note/address/bank: ≤200（201→422）
- email: 严格格式，\r\n、\n、逗号、非法地址全部 400 接收发票的邮箱格式不对
- title_type: ^(company|personal)$（大写/路径穿越→422 string_pattern_mismatch）

注入矩阵（全阴性）：
- payload: '、"、')、\、%27、--、/* */、' OR '1'='1、' UNION SELECT 1,2,3--、1' AND 1=randomblob(300000000)--、1);SELECT pg_sleep(3);--、1' AND SLEEP(3)--、1'||(SELECT 1)--、extractvalue(1,concat(0x7e,version()))、(SELECT sqlite_version())、'||(SELECT group_concat(name) FROM sqlite_master)||'、1=1::int、{"$ne":null}、\u0000、XML 实体、Jinja {{7*7}}
- 结果：200 原文回显或 400/422，零 SQL 报错
- 时间盲注中位：SLEEP 0.052s / pg_sleep 0.044s / randomblob 0.055s / 基线 0.052s

类型混淆：
- [] {} true -1 null 数组对象 → 422 string_type；10^400 大整数 → 422
- 1e309 / NaN / Infinity / -1e309 / 1e10000 → 500，21 字节 Internal Server Error，text/plain，无 traceback/源码/DB 指纹（pydantic 错误含 inf，FastAPI JSONResponse allow_nan=False 序列化抛 ValueError）
- 3000 层嵌套数组 → 500 同款裸响应；1200 层对象 → 400

二次注入：GET /shop/orders/{token}/invoice 原样回显 payload（参数化存储）；GET /shop/orders/{token} 28264B HTML 无 payload 标记。

/pay：POST 405；GET 303 到支付宝，?amount/?total_amount/?out_trade_no/?subject 全被忽略，biz_content total_amount 恒 4.67。