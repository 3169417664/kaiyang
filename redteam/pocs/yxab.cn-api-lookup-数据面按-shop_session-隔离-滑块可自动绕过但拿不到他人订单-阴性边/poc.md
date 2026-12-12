# yxab.cn /api/lookup 滑块可绕 ≠ 能读他人订单（阴性边界）

## 结论

滑块自动求解（kb 条目 `yxab-lookup-slider-captcha-gradient-track-auto-solve`）**成立且稳定**，但它是「闸门失效」而非「数据越权」。

## 实测判据

| 动作 | 结果 | 含义 |
|---|---|---|
| 同 shop_session，keyword=自建单邮箱 | `200 data.results[1]`，含 id/email/total_amount:"38.14"/status_label，`"scope":"你的订单"` | 该接口确实回吐订单对象 |
| 新建匿名会话，keyword=同一邮箱（3 笔自建单分别测） | `502 {"error":"未找到相关订单","code":"upstream_rejected"}` | 结果按会话隔离 |
| keyword=真实订单 id（25 字节 base64url） | `400 请输入平台订单号或下单时填写的邮箱` | 该 id 不是"平台订单号"格式 |
| GET /api/lookup/{真实id}、GET /api/orders/{真实id}、POST /api/lookup/{真实id}/unlock（匿名） | 全部 **nginx 404**（非应用层 403） | 详情路由连真实 id 也不放行 |
| 同会话连发 4 轮（间隔 3~4s） | `429 {"error":"操作太频繁，请稍后再试","code":"rate_limited"}`，退避恢复 | 自动化需节流，非无限高频 |

## 复现命令

```bash
cd /root/artex/data/sessions/conv-5865
python3 solve2.py --ip 43.163.237.89 --domain yxab.cn --keyword <邮箱>   # 单轮：取图→求解→check→lookup
python3 chain.py same                                                     # 同会话建单+lookup 全链
python3 cross.py                                                          # 跨会话同邮箱对照
```

## 证伪条件

若出现「跨会话同邮箱返回 results」或「`/api/lookup/{他人真实id}` 返回 200」，本阴性结论被推翻。

## 附带情报

- `POST /api/orders/{id}/submit` 返回 16688 上游表单：`shop_no=S705064`，字段仅 `goods_no/quantity/contact_email/channel_id/visitor_key`，**无金额、无签名位** → 金额篡改面在结构上不存在（与 fact 88847 一致）。
- 同一邮箱第二次建单返回 `409`（未取返回体），可用于存在性判断的侧信道。