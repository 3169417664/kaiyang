## 适用
交易所/券商类 Web 与 App，存在 `/xxx/fapi/user/v1/public/...` 这类"公开面"前缀。

## 判据
1. 匿名 GET 名录接口 → 200 `code:0` 且 items 可翻页；
2. 同前缀随机路径 → 403 `{"status":403,"error":"Forbidden"}`（证明逐路径白名单）；
3. 同一资源在不同端点返回不一致（一端全 null，另一端完整）→ 业务层可见性过滤遗漏。

## 收割脚本要点（python requests）
```python
params={"direction":"NEXT","limit":100}
# 下一页：params["id"]=items[-1]["leaderId"]；hasNext false 停止
# 去重 leaderId；统计 sum(totalFollowerMargin)/sum(followerCount)
```
仅读不写；对同族 place-leader-* 端点用同一 leaderId 交叉取证。

## 别浪费时间的方向（本次已证否）
- 路由头（X-Original-URL/X-Rewrite-URL/X-Forwarded-*）绕过 ACL：无效；
- 路径归一化（../、%2e%2e%2f、..;/、//、大小写、.json）：CDN 按字面前缀、后端按原始 URI 精确匹配，全部 403；
- tenant-id 切换跨租户：响应 md5 完全一致；
- avatar 所在 S3 桶 ListBucket：403 AccessDenied；
- place-leader-stats 顺序扫号：仅名录内 16 个 placeLeader 有数据，无隐藏记录。