# acg-faka 3.8.6 Index::pay 定性（已证否）

## 源码（app/Controller/User/Api/Index.php:487-516）
```php
public function pay(): array
{
    $equipment = 2;
    if (Client::isMobile())  { $equipment = 1; }
    if (Client::isWeChat())  { $equipment = 3; }
    $let = "(`equipment`=0 or `equipment`={$equipment})";
    if (!$this->getUser()) { $let .= " and id!=1"; }
    \App\Util\Schema::ensurePayAmountLimit();
    $pay = Pay::query()->orderBy("sort","asc")->where("commodity",1)->whereRaw($let)
        ->get(array_merge(['id','name','icon','handle'], \App\Util\PayLimit::LIST_COLUMNS))->toArray();
    hook(Hook::USER_API_INDEX_PAY_LIST, $pay);
    $pay = \App\Util\PayLimit::present($pay);
    $pay = \Kernel\Util\Lang::transList($pay, ['name']);
    return $this->json(200, 'success', $pay);
}
```
- 零请求参数读取：没有 itemId / tradeNo / num / payId。
- 零订单表访问、零业务写库（ensurePayAmountLimit 只是 schema 补列）；handle 仅作为字符串回显，不调用插件方法。
- 访客追加 `id!=1`，即 id=1 通道登录后可见（典型站内余额/人工通道）。

## 实测（fk.zzshu.pro，2026-11-12）
六发严格串行 8s、Chrome131 UA、Origin/Referer https://fk.zzshu.pro、-k --noproxy '*'、零 Cookie：
无参 POST / itemId=50 / itemId=-1 / tradeNo=299219835899860241 / GET / iPhone UA → **全部 200、706B、逐字节一致**：
```json
{"code":200,"msg":"success","data":[
 {"id":11,"name":"USDT-BEP20","handle":"UsdtPay","min_amount":0,"max_amount":0,"cost":0,"cost_type":0},
 {"id":12,"name":"USDT-TRC20","handle":"UsdtPay","min_amount":0,"max_amount":0,"cost":0,"cost_type":0},
 {"id":13,"name":"USDT-POLYGON","handle":"UsdtPay","min_amount":0,"max_amount":0,"cost":0,"cost_type":0},
 {"id":14,"name":"支付宝【4%】","handle":"Epay","min_amount":0,"max_amount":0,"cost":0.04,"cost_type":1}]}
```

## 结论
设计必需的公开面，最多算低价值信息暴露（暴露「装了 UsdtPay/Epay 两插件 + 易支付费率 4%」）。零商户参数、零限额真值、无 IDOR、无金额重算。不报漏洞。

## 资金链正确转向
- `POST /user/api/order/callback`、`/order/callbackTest`（免登录，见 UserVisitor 白名单）：验签/回调伪造才是资金链入口。
- 下单一侧 `Order::trade` 的金额/优惠券/限额校验。