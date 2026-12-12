# 收卡平台（99ka 系）匿名数据面速查 / 负性结论

## 前置条件
- HTTPS 出网可达目标；本机有代理时 **--noproxy '*'** 直连（否则 fake-ip / 代理改写会拿回前端外壳或超时）。
- 带桌面浏览器 UA（UA 置空易被前置 WAF 拦）。
- **无需任何账号 / Cookie / Token。**
- 关键：走**全路径路由** `api.php/Client/<action>`。不是 `api.php?action=xxx` 风格（与 的 `/api/<Controller>/<action>` 也不同，别照抄）。

## 一键脚本
```bash
TARGET=https://99ka.life
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/203.0.113.145 Safari/537.36'
C="curl -sS --noproxy '*' -A $UA"

$C "$TARGET/api.php/Client/home" # 分类 + 公告
$C "$TARGET/api.php/Client/getCardsByCategory?cid=33&shopid=0" # 全量卡种目录（cid 从 home 的 categories[].id 取）
$C "$TARGET/api.php/Client/getCardDetailFull?id=3593&shopid=0" # 卡种详情：格式正则/样例/note
$C "$TARGET/api.php/Client/getMarketSupplyDemand?card_id=3593&face_value=100" # 实时成交行情
$C "$TARGET/api.php/Client/getWithdrawSetting" # 提现额度/费率
```

## 判据（全部 code:1 = 匿名成功）
- `/Client/home` → `{"code":1,...,"data":{"notice":"...","categories":[{"id":33,"name":"电商卡"},...]}}`
- `/Client/getCardsByCategory?cid=33&shopid=0` → 200、约 16KB，`data.cards[]` 每项含 `id/name/price_list`（逐面值回收折扣）
- `/Client/getCardDetailFull?id=<cardId>&shopid=0` → `{"name":"京东E卡","card_no_rule":"^不限制^-:","card_pwd_rule":"16^不限制^-:","lizi":"<卡号兑换凭证样例>","note":"..."}` —— **card_pwd_rule 即兑换凭证位数判据**（如京东E卡 16 位），可做卡码格式校验器/生成器的规则来源
- `/Client/getMarketSupplyDemand?card_id=&face_value=` → `data.orderList[]` 含 `{"timeStr":"11-10 01:54","discount":95,"count":2}`，`inventoryTotal`；timeStr 是当前时间附近 ⇒ 真实在营、非静态页
- `/Client/getWithdrawSetting` → `{"bank_min":1,"bank_max":50000,"ali_min":1,"ali_max":50000,"bankfeilv":"1","alifeilv":"0","time_hint":"提现时间7*24小时","same_amount_hint":"当天内请勿提现相同金额"}` —— 出款侧限额/费率口径（1% 银行 / 0% 支付宝，单笔 1–50000）

## 负控 / 边界（这条是「到不了钱」的关键）
- 写面与用户面全部 `{"code":0,"msg":"请先登录","login":true}`：`submitCard` / `getBatchDetail` / `getWithdrawRecords` / `getUserInfo`。
- 登录强制短信验证码；自造号码 `sendLoginSms{"phone":"13800138000"}` → `{"code":0,"msg":"黑名单"}`（号段/号码被拦，无法自助注册）。
- 前端「管理员通道」依赖第三方 app.target173.example.com 的 openId + Bearer 三元组，自成体系，与此 API 无交集。
- 结论：**无库存匿名直读、无 admin 泄露、无鉴权豁免动作**。故无法匿名提交卡、无法当验真 oracle、无法触发出款。仅作：卡格式判据数据源、变现价目/提现费率参考。

## 失败常见原因
- 用 `api.php?action=Client.xxx` 或 `/api/Client/xxx` 打 → 404/空，路由风格不对。
- 不带 `shopid=0` → 部分 action 返回该品牌下空数据；`cid`/`id`/`card_id` 必须用上一接口返回的真实值。
- 走了代理 → 回包变前端 HTML 或超时，加 `--noproxy '*'`。
- 把 code:0 + "请先登录" 误判成"接口挂了" ⇒ 其实是鉴权层正常，属设计如此，不是可绕过点。

## 复用提示
- 同套源码的白牌前端站（另一个域绑定同一后端）一般打同一组 `api.php/Client/*`。先 `/Client/home` 指纹（返回 code:1 + categories）再逐个读。
- 同类系统（卡回收）横向对比： 系为 `/api/<Controller>/<action>` + ThinkPHP；voucherbuyer 为 `/api/Product|Setting|TransferMethod`；本系为 `api.php/Client/<action>`，三者判据互不通用。
