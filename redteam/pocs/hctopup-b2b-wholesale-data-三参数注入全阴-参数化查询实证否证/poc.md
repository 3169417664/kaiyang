# GET https://b2b.hctopup.com/wholesale/data 注入阴性结论

## 结论
三参数（category / payment / customer_group_ids）均为参数化查询或强类型白名单，**无 SQL 注入面**。后续 worker 不要再走这条轴。

## 基线（可复现的噪声底）
```
GET /wholesale/data?category=100077&payment=USD&customer_group_ids=9
→ 200 / 482B / products=1 / price=$0.0100
92 个基线样本：耗时 median=0.701s, min=0.607s, max=1.729s；字节漂移 0B
```

## 逐档矩阵（节选，完整见 task 185 / i115760 的 MATRIX.tsv）
| 参数 | 载荷 | 状态 | 字节 | 耗时 | 判定 |
|---|---|---|---|---|---|
| customer_group_ids | `9` | 200 | 482 | 0.70 | 基线 VIP $0.0100 |
| customer_group_ids | `1` | 200 | 502 | 0.82 | level1 $9,999,999.0000 |
| customer_group_ids | `9 AND 1=1` | 200 | 130 | 0.68 | products[] 空 |
| customer_group_ids | `9 AND 1=2` | 200 | 130 | 0.63 | 与 1=1 **同长无分叉** |
| customer_group_ids | `9' AND '1'='1` | 200 | 134 | 0.64 | 无分叉 |
| customer_group_ids | `9' AND '1'='2` | 200 | 134 | 0.68 | 无分叉 |
| customer_group_ids | `9 AND SLEEP(3)` | 200 | 135 | 0.69/0.83/0.69 | **SLEEP 未执行** |
| customer_group_ids | `1 AND SLEEP(5)` | 200 | 135 | 1.66/0.92/1.71 | 落在基线 max 1.73s 内 |
| customer_group_ids | `1 AND SLEEP(0)` | 200 | 135 | 0.61/0.68 | 与 SLEEP(5) 不可区分 |
| customer_group_ids | `1) AND SLEEP(5)-- -` | 200 | 140 | 0.70/0.64 | 无抬升 |
| customer_group_ids | `1 AND (SELECT SLEEP(5))` | 200 | 144 | 0.81/0.74 | 无抬升 |
| customer_group_ids | `1 AND BENCHMARK(3000000,MD5(1))` | 200 | 152 | 0.71/0.69 | 无抬升 |
| customer_group_ids[] | `9&[]=1` | 200 | 867 | 0.75 | 回显 ["1","9"], products=2（whereIn 语义） |
| customer_group_ids | `9.9` / `9e0` / `+9` / `0x39` / `9,1` / `abc` | 200 | ~124 | ~0.64 | 全部 products[] 空（无强转、无 hex 解析） |
| customer_group_ids | `%209%20` / `9%0A` | 200 | 482 | 0.62/0.84 | 归一为 9（trim） |
| category | `100077'` / `100077"` / `100077\` / `100077)` | 200 | 484~486 | 0.64~1.75 | 仍命中 $0.0100（intval 强转） |
| category | `100077 AND 1=1` / `1=2` | 200 | 498 / 498 | 0.65/0.73 | 字节差 = 载荷长度差，非结果差 |
| category | `100077' AND '1'='1` / `'1'='2` | 200 | 506 / 506 | 0.72/0.69 | 无分叉 |
| category | `100077 AND SLEEP(5)` | 200 | 508 | 0.78/0.70 | 无抬升 |
| category | `100077' AND (SELECT SLEEP(5))-- -` | 200 | 536 | 0.89 | 无抬升 |
| category | `0 OR 1=1` / `abc` | 200 | 126 / 116 | 0.66/0.68 | 归 0，products[] 空 |
| category | `10007%` / `0x313030303737` / `UNION SELECT 1,2,3-- -` | 200 | 122~528 | 0.62~0.75 | 均不额外命中 |
| payment | `USD'` / `USD"` / `USD\` / `USD' AND SLEEP(5)-- -` / `USD' UNION SELECT 1-- -` | 200 | 480 | 0.63~0.76 | 去掉货币符号的 "0.0100"（币种表未命中但数值照返 → array_map 非 SQL 拼接） |
| payment | `EUR` | 200 | 491 | 0.62 | €0.0090（币种符号查表，证明该参数不进 SQL） |

## 报错面
- 83 档 err_markers 命中 = **0**：无 SQLSTATE / SQL syntax / PDOException / Illuminate\ / Whoops / Unknown column / at line。
- Laravel APP_DEBUG=false：`payment[]=USD` 触发未处理异常 → HTTP 500 / 33B `{"message": "Server Error"}`（无 Accept 头时 6609B 通用 HTML「Server Error」页），无堆栈、无表名、无查询原文。

## 证伪条件
若后续任一 SLEEP 载荷出现 ≥3s 阶梯抬升，或 `AND 1=1` / `AND 1=2` 出现 products 条数差，则本结论证伪。

## 附带可用的正面信息（非注入）
- `category` 缺省或为空 → 200 / 413826B / **products=1074 条全量目录 + 全档位价格阶梯**（含 $0.01 与 $9,999,999），比已知的「VIP 单条」暴露面大三个数量级；属同一未授权读类的放大，不是新洞。
- `customer_group_ids` 被原样回显进 JSON（`9'-- -` → `["9'-- -"]`），但 content-type: application/json + nosniff，无 XSS 落地条件。
- 参数名爆破 55 个（page/limit/search/sort/voucher/code/product_id/sku_id/group_id…）benign 值全部 482B 无差异 → 接口只吃三个参数，无隐藏参数。
- HPP：category 传两次取后者；customer_group_ids 传两次取后者。
- POST 到该路由 → 405 / 109B，仅 GET。