【适用】同族 saas-pro 博彩平台 /d msgpack 网关（www.548619.me 实证，2026-11-09）。

【第 4 态判别器】对 /d/frontend/finance/ 下任意未知叶子 POST（msgpack 空体 {} 或 form 空体），服务端返回：
  HTTP 200 / 85B / msgpack {"code":"C0010","msg":"资源未找到: {0}","data":null,"success":false}
  —— msg 文本保留未填充占位符 {0}，Server: IIS，Content-Type: application/octet-stream，与 content-type 无关（form 同样回）。
该回复与随机不存在路径（如 /d/frontend/finance/zzznotexist_xxx）逐字节同构 → 是前缀级 catch-all，不是路由存在信号。

【阳性锚点】真实叶子对照：
  POST /d/frontend/finance/index {} → 200/47241B code=200（40 渠道树）
  POST /d/frontend/finance/offlineCharge {} → 200/99B code=C0000「网络异常，请联系客服！」（缺 req 参数时业务层回包）

【正确三态口径（本平台修正版）】
  405 nginx = 前缀未被反代
  与不存在路径回包同构（200/85B C0010 {0}）= 已反代、叶子无路由
  非 catch-all 业务码（C0001/C0009/C0026/C0000/200+data）= 路由存在

【教训】原三态判据「404 空体=无路由」在本前缀失效：若不做"随机不存在路径"并列对照，10/10 个候选叶子会被误判为回调面存在。任何对 /d/frontend/* 的阴性判定都必须带一条随机不存在路径对照。

【验证记录】2026-11-09 07:52-07:58 UTC，平台跳板 urllib+msgpack+浏览器头+设备头四件套+Authorization，单发间隔≥3.2s 共 14 发：10 候选（notify/payNotify/rechargeNotify/callback/payCallback/rechargeCallback/asyncNotify/returnUrl/confirm/verify）全中 catch-all；A 阴性对照（随机路径）同形；B/C 阳性对照（index/offlineCharge）形态完全不同；form 编码换型 1 发仍 catch-all。落盘 /root/artex/data/tasks/160/i32220/{probe_out.json,control_out.json,ct_probe.json}。结论：公网 /d/frontend/finance 下无商户侧支付回调叶子。