# 负事实：admin.predyx.pro Basic 常见字典 19,702 组全阴性

## 目标
- https://admin.predyx.pro/admin/（82.148.247.73:443，Host: admin.predyx.pro）
- nginx/1.28.3 (Ubuntu)，HTTP Basic realm="Predyx admin"
- 失败基线：HTTP 401，Content-Length 188，body md5 c5af872b3b5030602c88c4bec57e33de

## 已尝试（全部 401）
| 批次 | 构成 | 次数 | 结果 |
|---|---|---|---|
| 1 | admin×SecLists 10k 前4000；administrator/predyx/root/ops/deploy/support/portfolio 各×前250；8用户×120品牌变体 | 6702 | 401×6702，err=0 |
| 2 | admin×SecLists 10k 第4001–10000（admin 覆盖完整 top-10k） | 6000 | 401×6000 |
| 3 | 7 个候选用户名各×top-1000 | 7000 | 401×7000 |
| 特例 | Admin/ADMIN/Administrator/PREDYX、admin:、:admin、:password、root:toor 等 | 13 | 401 |

- 速率：13.0 rps / 8 线程 / 令牌桶；三批分别 516s、462s、538s；全程无 429/403/5xx、无 Retry-After、无连接重置。
- 时延：首20中位数 16.8/20.7/13.8ms，末段中位数 16.3/13.2/13.3ms → 无 tarpit。
- 双通道：curl --resolve admin.predyx.pro:443:82.148.247.73 https://admin.predyx.pro/admin/ 抽测 20 组 → 401/188B 一致。

## 结论
常见/通用口令字典对该管理面无效（与 #10769 的 200 组品牌派生合计 19,902 次失败）。
“无限速可猜解”的控制缺失仍成立，但凭据强度本身未被攻破。