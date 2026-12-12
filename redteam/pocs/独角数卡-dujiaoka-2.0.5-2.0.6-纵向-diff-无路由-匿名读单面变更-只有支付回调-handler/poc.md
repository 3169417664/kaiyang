## 取源（GitHub 已清空）
- `git clone https://github.com/assimon/dujiaoka.git` → 仅 1 个 commit(ea5347d, 2026-10-22)、只有 README.md；`gh/assimon/dujiaoka@master/routes/common/web.php` → 404。2.0.6 是公开可得的最新快照。
- 历史版本从 jsDelivr 缓存：
  - 文件清单：`curl https://data.jsdelivr.com/v1/packages/gh/assimon/dujiaoka@<ver>?structure=flat`
  - 取文件：`curl https://cdn.jsdelivr.net/gh/assimon/dujiaoka@<ver>/<path>`
  - 可用版本：2.0.0–2.0.6（2.0.7/2.1.0/3.0.0 均 404）

## 用 hash 清单做差分（比逐文件下载快）
```python
import json
def load(v):
    d=json.load(open(f"files-{v}.json")); return {f["name"]:f["hash"] for f in d["files"]}
a,b=load("2.0.5"),load("2.0.6")
print("added",[k for k in b if k not in a])
print("removed",[k for k in a if k not in b])
print("changed",[k for k in a if k in b and a[k]!=b[k]])
```

## 结论
- 2.0.5→2.0.6：added 0 / removed 0 / changed 15 —— HomeController、12 个 Pay 控制器、EmailTest 表单、Jobs/MailSend、luna/_notice.blade、README。**OrderController / OrderService / OrderProcessService / routes/* 全部 hash 未变** → 匿名读单面（/detail-order-sn/{SN}、/bill/{SN}、/search-order-by-sn|email|browser、/check-order-status/{SN}）在 2.0.6 中一行未改，既没补归属校验也没删路由。
- 唯一安全相关改动：各 Pay 控制器的 notifyUrl 新增 `if($payGateway->pay_handleroute != '<对应路由>') return 'fail';` 修「跨网关回调签名混淆」；HomeController 仅安装流程 register→DB::purge()。属支付面，需网关密钥，非通用未鉴权读取。
- 2.0.4→2.0.5：added 13 / changed 34（OrderController、OrderService、OrderProcessService、app/Admin/routes.php、config/dujiaoka.php 等），其中 by_amount 校验收紧为 `['required','integer','min:1']`，新增 validatorLoopCarmis 与后台 Carmis 卡密管理（resource carmis + import-carmis，仅 admin 路由）。

## 目标侧验证口径（现网派生版）
- 抓 `/`、`/buy/<gid>`、`/order-search`，把页面里所有 `<form action>`、`href`、内联 JS 里的端点与上游 `routes/common/web.php` 的 13 条路由逐条比对；上游路由表之外的 action 才是商家自定义路由，按 548B/md5 370e16c3=不存在、419/405/302=存在 的 oracle 各发 ≤1 条只读请求。
- 实测 pgid.cn：4 个页面只出现 create-order / order-search / search-order-by-{sn,email,browser} / buy/{id} / /，无自定义路由 → 无需追加探测。