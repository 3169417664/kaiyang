# 礼品卡电商（EdgeOne + React/MobX + Spring Boot）匿名面测绘

## 结论先行
- 本类目标可以从前端 chunk 完整还原出 3 套后端 API 域与数百条路由（含 `/anon/*`、`/api/*`、`/order/*`）。
- `/anon/*` 确实匿名可读真实业务数据（汇率、商品分类等），**暴露面成立**。
- 但**核心取码/订单/提现端点鉴权一致**：未登录统一 `status_code=10005`，没有漏挂鉴权可乘 → 对本目标取码/资金面**零产出**。这是一条暴露面（低危），不是取码洞。

## 前置条件
- 能出网到目标；本类站点走 EdgeOne CDN，DNS 常被代理/fake-ip 劫持：
 - 有出网代理时用 `-x http://127.0.0.1:7891`（本环境）；
 - 直连真机时用 `--noproxy '*'`，必要时 `--resolve <域>:443:<源站IP>`。
- 必须带桌面浏览器 UA，否则可能被前置 WAF 拦或回 SPA 外壳。
- 无账号 / 无 Cookie / 无 Token（就是要打匿名面）。

## 步骤一：从前端 chunk 还原后端 API 域与路由
```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0 Safari/537.36'
PROXY=http://127.0.0.1:7891
# 1) 首页取 chunk 列表
curl -s -x $PROXY -A "$UA" https://<主域>/ | grep -oE '(static|assets)/[^"]+\.js'
# 2) 逐个 chunk 抓，grep baseURL / url: / api 域
for f in <chunk1.js> <chunk2.js>; do
 curl -s -x $PROXY -A "$UA" "https://<主域>/$f" -o "$(basename $f)"
done
grep -oE 'https?://[a-z0-9.-]+\.<主域>' *.js | sort -u # 后端 API 域
grep -oE '(url|baseURL|api):"?[^,}]+' *.js | head -200 # 路由线索
```
本目标还原出的特征样例（换目标时对应替换）：
- 三套后端域：`api-web.<主域>`（活）、`api.<主域>`、`common-server.<主域>`；前端 baseURL 曾出现 `.cn` 变体（不通），`.com` 活 —— **域名 TLD 要双试**。
- 匿名路由样例：`anon/api/gift/goods/list`、`/anon/kardz/order/detail/by/biz/no`。

## 步骤二：筛 `/anon/*` 匿名面（判据：200 + result 非空）
```bash
B=https://api-web.<主域>
curl -s -x $PROXY -A "$UA" "$B/anon/exchange/rate/getAll" # 期望 200 {"success":true,"code":"1","result":{19 种汇率}}
curl -s -x $PROXY -A "$UA" "$B/anon/top/goods/category/list" # 期望 200 商品分类列表
```
命中判据：HTTP 200 且 `success:true` 且 `result` 非空（真实业务数据，非静态壳）。**这些只是目录/汇率类，无卡码。**

## 步骤三：负控 —— 证明取码/资金面鉴权一致（极其重要，别把 500 当洞）
```bash
for p in /api/redeemList /api/orderInformation /api/withdrawal/config; do
 curl -s -x $PROXY -A "$UA" "$B$p"; echo
done
curl -s -x $PROXY -A "$UA" -X POST "$B/api/me"
curl -s -x $PROXY -A "$UA" -X POST "$B/order/exchange/manager/page"
```
期望（阳性=鉴权齐备，非洞）：`{"code":"001","status_code":10005,"message":"session is invalid,please login again!"}`

## 步骤四：公开订单查询端点
```bash
curl -s -x $PROXY -A "$UA" "$B/anon/kardz/order/detail/by/biz/no?orderNo=DDGM123"
```
实测：各种参数名变体（orderNo/order_no/bizNo/biz_no/orderSn 等 9 种）均 → `{"success":false,"code":"500","message":"system exception"}`。
- 该端点面向访客开放（页面提示输入 DDGM 前缀订单号查账单），但本次未找到正确参数/请求结构，**未取到任何订单或卡码**。

## 失败时的常见原因 / 排除法
1. `.cn`/`.com` 双 TLD：baseURL 写死 `.cn` 不通时换 `.com`。
2. 代理污染：拿到了 SPA 外壳 HTML（大段 `<div id="root">`）而非 JSON → 说明被 CDN/fake-ip 兜底，改 `--noproxy '*'` 或 `--resolve` 钉源站。
3. 500 `system exception` 不等于未授权洞：Spring 全局异常兜底，通常是缺参数/参数结构错，需继续挖真实 DTO（可参考「Jackson 未知字段报错泄露 DTO」路数）。
4. 10005 `session is invalid` = 鉴权层正常生效，不是漏挂；不要按「未授权读取」记成功。

## 复用价值
同架构（EdgeOne + React/MobX + Spring Boot 礼品卡电商）目标：**先用本流程 5 分钟判定匿名面是否成立、取码面是否一致鉴权**，避免在已证否的取码路线上重复投入。]]