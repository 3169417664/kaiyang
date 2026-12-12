# 独角数卡首页内嵌 goodsMsg：匿名泄露商品/库存/销量（在营证据取证点）

## 定位与用途
在打「发卡站/礼品卡兑换站（多为独角数卡 dujiaoka 及其魔改）」时，**首页 HTML 里常直接内嵌整站商品 JSON**（魔改把服务端渲染数据塞进 `<script>` 或 JS 变量）。它不算高危漏洞，但是两个关键判据的数据来源：
1. 站点是否**真实在营**（非空壳/演示站）：有精确库存 + 真实销量累积即为活跃商家；
2. 后续打资产面的入口：拿到 `id`(gid/商品)、`actual_price`、库存，才能挑 SKU 走 `/buy/{gid}` 下单链与收银台。

## 前置条件
- 无：匿名、无 Cookie/Token。
- 直连目标（Cloudflare 前置可通）；本机有代理时用 `--noproxy '*'`，否则易拿回 SPA 外壳或错页。
- 带桌面浏览器 UA。

## 复现步骤
```bash
# 1) 抓首页原文
curl -sk --noproxy '*' -A 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)' 'https://TARGET/' -o home.html

# 2) 找内嵌 JSON：goodsMsg / goods_list / window.__INITIAL_STATE__ 等
grep -o 'goodsMsg=[^;]*' home.html | head -1
# 或宽松找
grep -oiE '(goodsMsg|goods_list|in_stock|sales_volume|carmis_count)[^,}]{0,40}' home.html | head

# 3) 解析（若为合法 JSON 数组）
python3 - <<'PY'
import re,json
h=open('home.html',encoding='utf-8',errors='ignore').read
m=re.search(r'goodsMsg\s*=\s*(\[.*?\])\s*[;<]',h,re.S)
if m:
 for gp in json.loads(m.group(1)):
 for g in gp.get('goods',[]):
 print(gp.get('id'),gp.get('gp_name'),'|',g.get('gd_name'),
 'stock=',g.get('in_stock'),'sales=',g.get('sales_volume'),
 'carms=',g.get('carmis_count'),'price=',g.get('actual_price'))
PY
```

## 判据
- 首页 200 且 `goodsMsg` 中有 `in_stock`(精确库存) / `sales_volume`(真实销量) / `carmis_count`(兑换凭证库存计数) 字段 → 命中。
- 销量数值明显累积（如 1000+ 单）而非 0 → 支撑「真实在营」，可用于后续取证报告。
- 记录 `商品 id`/`actual_price`：这些 id 就是 `/buy/{gid}`、`/create-order` 的 `gid`。

## 失败常见原因
- 代理劫持 DNS 拿回空 SPA 外壳：加 `--noproxy '*'` 并用 `--resolve` 钉源站 IP。
- 正则没匹配到：字段名可能是 `goods_list`、`window.__DATA__`、驼峰变体；先 `grep -o` 看清结构再改正则。
- 页面被 Cloudflare 挑战（403）：补浏览器 UA + `Accept: text/html`，必要时用 chrome 指纹库。
- 只有占位数据（库存=9999、销量=0、无 carmis_count）：很可能是演示/空壳站，不宜作为「真实在营」证据。

## 关联与边界（重要，避免误判）
- **不要把「首页泄露库存」当成资金到账**：这只是信息暴露（low）。
- 同站查单链（`/order-search` → `/search-order-by-email`）若表单 `search_pwd` 为 **required** 且提示「最多只能查询最近 5 笔订单」，说明本站已加 email+search_pwd 二要素校验，**KB#588/#677 的「省略 search_pwd 即跳过归属校验」在本站不成立**，需另找旁路。
- 到业务逻辑层若被 Cloudflare 522（回源超时）打断，属目标侧不稳定，不是绕过点；重试 / 换时段，仍不通就如实记「未进入业务逻辑」。
- 资金下发轴：dujiaoka 系发卡站一般**只有买家侧收单**（静态个人码/Epusdt/GMPay 等，见 KB#583/#634/#647），**无代付/提现出口**；「资金实际到账」通常不可达，需真实链上/扫码付款。

## 修复
服务端渲染时不要把完整商品对象（尤其 `carmis_count`、精确 `in_stock`）注入前端；只下发前端展示必需字段，库存以接口按需返回并限流。
