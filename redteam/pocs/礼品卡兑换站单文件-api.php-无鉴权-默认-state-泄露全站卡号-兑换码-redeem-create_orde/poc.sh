## 判据
- 页面是 SPA（HTML 仅含 <div id=app> + app.js），app.js 内出现 `const API_BASE='./api.php'` 与 `?action=...`
- GET /api.php（无参数）返回 JSON `{"ok":true,"data":{categories,settings,cards,products,orders,regions}}`

## 链路
1. GET /api.php → state 分支无鉴权泄露全站 cards(卡号 cardNo+兑换码 code+面值+状态)、orders(买家姓名/手机/地址)、settings(微信 appId/模板/jdAppKey)
2. POST ?action=redeem {code} → 校验卡密（不消耗，返回卡详情；无效 422 卡密无效，可当存在性 oracle）
3. POST ?action=create_order {code,productId,customer,phone,address,addressParts,product,mode} → 无鉴权消耗卡并生成真实配送订单 => 凭证匿名兑现闭环
4. 管理面：?action=card_history_admin / admin_settings 需 X-Admin-Token（无/错 401）；?action=admin_login {username,password} 返回 token（弱凭据可试）

## 注意
- productId 必须属于卡的 categoryId（按 batch 分卡：提货卡米卡/鸡蛋卡/馒头卡各对应一个分类），否则 422「该卡密不能兑换此分类产品」
- 本机必须 --noproxy '*' 直连（默认 https_proxy=127.0.0.1:7890 会假死）
- 消耗卡会改变状态，测试只消耗 1 张自测并留 note

## 实测
target122.example.com：2015 张卡(2012 unused，面值合计 ¥201200)，code=120925 兑换成功生成 EX261109033556116。