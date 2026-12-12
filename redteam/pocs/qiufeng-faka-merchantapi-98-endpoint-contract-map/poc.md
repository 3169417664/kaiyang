# 秋风发卡系 /merchantApi 商家端 98 个接口契约与实测鉴权状态

## 物料获取（Vite 常规套路，20 个请求内拿全）

```bash
# 1) 入口 HTML：抽 index.<hash>.js 与 modulepreload
curl -sS -k -4 --noproxy '*' "https://<target>/package/merchant/" -o idx.html
grep -oE '/package/merchant/assets/[A-Za-z0-9_.\-]+\.js' idx.html
# 2) 入口 bundle（qfcc99 实测 456464B / md5 4a7ff49402d021bd6ba01f76fe93d934）
curl -sS -k -4 --noproxy '*' "https://<target>/package/merchant/assets/index.<hash>.js" -o m.js
# 3) 路由表 → lazy chunk 清单（实测 73 个）
grep -oE 'path:"[^"]{1,40}",[^}]{0,200}assets/[A-Za-z0-9_.\-]+\.js' m.js
# 4) 入口 bundle 本身只有 5 个直调接口，业务接口全在 chunk 里
grep -ohE '/merchantApi/[A-Za-z0-9_]+(/[A-Za-z0-9_]+)?' m.js | sort -u
# 5) 按路由业务价值下 chunk（<20 个），再 grep 全量
grep -ohE '/merchantApi/[A-Za-z0-9_]+(/[A-Za-z0-9_]+)?' c_*.js | sort -u
```

## 控制器 → chunk 路由映射（qfcc99 2026-11 构建，hash 会变、路由名稳定）

| 路由 | chunk | 涉及控制器 |
|---|---|---|
| `/goods/goods_card_storage_list` | index.83522969.js | goodsCardStorage/list |
| `/goods/goods_card_storage_add` | index.964973bb.js | GoodsCardStorage/add、batchClear/RestoreCard/UnFirst/batchFirst/batchDelete、exportCardsUrl |
| `/my_agent/pool` | pool.be533631.js | GoodsPool/info、refresh、update |
| `/order/list` | index.35725393.js | order/list、order/exportCards、Order/orderInfo、Order/reissueCards |
| `/order/over_sold_list` | index.f9796ada.js | order/overSoldList |
| `/order/buyer_black` | index.dcc583b8.js | OrderBuyerBlack/list、addByOrder、delete |
| `/user/wallet` | index.086a923e.js | wallet/info、operateRecharge、pointRecharge、depositRecharge、updateCollect |
| `/user/money-log` | index.e968534a.js | wallet/moneyLog |
| `/user/cash_log` | index.495b6a2b.js | wallet/cashLog、applyCash |
| `/user/freeze_log` | index.5a60bed1.js | wallet/freezeLog |
| `/goods/list` | index.745fb9ee.js | Goods/list、info、delete、update、statusUpdate、getLink、resetLink、resetShortLink、batchDelete |
| `/goods/category` | index.da05d4cf.js | goodsCategory/list、GoodsCategory/listAll、update、delete、statusUpdate、getLink、resetLink、resetShortLink |
| `/user/invite` | index.2213658e.js | Invite/codeList、codeCreate、codeDelete、childList、childOrderList、exportCodesUrl |
| `/shop/setting` | index.5eadadc9.js | shop/setting、updateParams、updateShopStyle、customStatus、getLink、upload/file |
| `/shop/payment` | index.d98a9713.js | payment/info、channel、updateChannelStatus、updatePaymentSort、ChannelAccount/{list,detail,accountFields,update,changeStatus,delete} |
| `/shop/analysis` | index.412093a8.js | shop/analysisChart、analysisData、analysisReport、exportReport |
| `/user/setting` | index.400bef43.js | user/userinfo、updateUsername/Password/Email/Mobile、updateSafeMode、upload/file |
| `/login` `/register` `/forget` | index.d81cb0be / register.5a183fd9 / forget.a7e7e571 | user/login、user/checkToken、email/send、sms/send、Common/captchaStart |
| `new-layout` | new-layout.e7b06a17.js | system/config、message/unReadCount、dashboard/popNotice、Themes/list、GoodsEquityApp/* |

## 全量 98 个唯一字面量（按控制器分组，可直接当目录字典）

- **ChannelAccount**(6): accountFields, changeStatus, delete, detail, list, update
- **Common**(1): captchaStart
- **dashboard**(1): popNotice
- **email**(1): send ｜ **sms**(1): send
- **Goods**(11): batchDelete, delete, getLink, info, list, recycleList, resetLink, resetShortLink, restoreGoods, statusUpdate, update
- **GoodsCardStorage / goodsCardStorage**(11): GoodsCardStorage/add, batchClear, batchRestoreCard, batchUnFirst, recycleList, restoreCard, exportCardsUrl ｜ goodsCardStorage/batchDelete, batchFirst, delete, list
- **GoodsCategory**(7): delete, getLink, listAll, resetLink, resetShortLink, statusUpdate, update ｜ goodsCategory/list, goods/updateGoodsTypeSort
- **GoodsEquityApp**(4): delete, myList, storeList, update
- **GoodsPool**(3): info, refresh, update
- **Invite**(6): childList, childOrderList, codeCreate, codeDelete, codeList, exportCodesUrl
- **message**(1): unReadCount
- **OrderBuyerBlack**(3): addByOrder, delete, list
- **order / Order**(6): order/exportCards, order/list, order/overSoldList, Order/orderInfo, Order/reissueCards
- **payment**(4): channel, info, updateChannelStatus, updatePaymentSort
- **shop / Shop**(11): shop/analysisChart, analysisData, analysisReport, customStatus, exportReport, getLink, setting, updateParams, updateShopStyle ｜ Shop/customStatusMsg
- **system**(1): config ｜ **Themes**(1): list ｜ **upload**(1): file
- **user**(8): checkToken, login, updateEmail, updateMobile, updatePassword, updateSafeMode, updateUsername, userinfo
- **wallet**(8): applyCash, cashLog, depositRecharge, freezeLog, info, moneyLog, operateRecharge, pointRecharge, updateCollect

## 实测鉴权状态（qfcc99.com，2026-11-12，零 Cookie，30 发内）

| 类别 | 结果 |
|---|---|
| 27 条业务读接口（凭证库存/号池/订单/钱包/提现/对账/invite/payment/shop/analysis） | **全部 HTTP 200 + body code:401「请先登录！」66B**，去 `time` 后 26 份 md5 全等 `b750b849b76d…` ⇒ 统一中间件 |
| 换 `GET` 方法 / 带匿名 C 端 PHPSESSID（`GET /shop/<店铺>` 取的） | 均同一 401 / 66B ⇒ merchantApi **不吃**「任意 C 端会话」（对照 KB#27334 的 adminApi 路径闸门可被抹平，两套不同） |
| 随机控制器基线 | `404 / 2308B / text/html`，md5 `6746386d5dbe76613c7f484954488d49` |
| 唯一放行 | `POST /merchantApi/system/config` `{}` → **200 / 2174B / code:1**（见 KB `qiufeng-faka-merchantapi-system-config-unauth-4th-prefix-copy`） |

## 结论 / 复用价值

- `/merchantApi` 是**纯管理面**：需有效商家会话，零鉴权读面不存在（27/27 阴性，已穷尽读类差集）。
  想打凭证库请走 `/shopApi`（`Shop/selectCards`、`Order/exportCards`，见 KB#27557 / #27264）。
- 本清单是**拿到任一商家会话后的现成读面索引**；三个导出点
  `goodsCardStorage/exportCardsUrl`、`order/exportCards`、`Invite/exportCodesUrl` 是凭证/邀请码外流的首选（本轮零调用）。
- 商家会话获取路径已有两发弹药：KB#27482（`user/login` password 数组 TypeError→商户存在性 oracle + 无验证码通道）、
  KB#27294（captcha `sign=MD5(MD5(code+ip)+"JING")` 算法化绕过）。