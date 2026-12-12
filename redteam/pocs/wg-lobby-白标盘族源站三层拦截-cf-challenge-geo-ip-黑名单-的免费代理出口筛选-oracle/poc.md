# 干净出口筛选 oracle（含 2026-11-15 工程化收口）

## 前置条件
- 目标为 CF challenge + 源站 geo 中间件 + 登录失败 IP 黑名单 三层拦截站
- 免费代理候选源：geonode（按国）+ monosans proxies.json + proxy-list.download（CN/HK/SG/JP/KH/MM/MY/TH/VN，http+socks4）
- 工具：curl 8.x + python3/requests

## 分类 oracle（对目标首页发一请求即可判型）
| 现象 | 判型 |
|---|---|
| 403 + body 含 cf-mitigated | cf_challenge（需浏览器配方，见另条） |
| 200 / ~11566B geo 拦截页 | geo 封（出口地区不对） |
| 403 / 11609B「已被限制」 | IP 黑名单（登录失败触发） |
| 200 / 7974B「用户登录」 | clean ✅ |

## 复现命令
```
# 终验某出口
curl -sk -x http://<出口IP>:<端口> https://<目标>/ -o out.html -w 'code=%{http_code} size=%{size_download}\n'
# clean 判据：code=200 size=7974，body 含「用户登录」

# 出口失活/被拉黑时重筛（约 5 分钟）
python3 rescreen.py   # cands.json 730 候选 + proxy-list.download 增量
# 连续 3 轮命中同一干净出口即认为稳定可用
```

## 黑名单 TTL（实测坐实）
登录失败 IP 拉黑 TTL ≥1.5-2h：111.201.120.53 / 111.192.42.91 拉黑后 >1.5h 复测仍 403/11609B。**登录动作必须避开已拉黑出口，拉黑后等 2h 或换出口，不要原地重试堆积失败。**

## 2026-11-15 可用出口（验证时点）
- http://111.192.57.155:8888（CN）——连续 3 轮 ~22 分钟稳定 200/7974B「用户登录」，curl 独立复测通过
- 历史干净出口 111.201.120.53 / 111.192.42.91 / 221.223.203.55 已全部撞 403/11609B 黑名单页，45.15.10.174 / 175.161.75.215 / 58.18.39.58 / 116.233.142.167 已失活

## 失败常见原因
- 出口为免费代理，存活窗口历史 <5min——登录/下注前先发首页探测确认 clean，再立刻做业务动作
- 复测返回 cf-mitigated / 11566B geo 页 / 11609B 黑名单页任一 → 该出口结论过期，重跑 rescreen.py
- 登录失败会拉黑当前出口 IP，且 TTL≥1.5-2h——密码尝试次数要克制，一次失败立即换出口

## 关键结论
CN 干净出口可整体绕过 CF+geo+黑名单三层，无需 cf_clearance（finding 392 结论续存）。