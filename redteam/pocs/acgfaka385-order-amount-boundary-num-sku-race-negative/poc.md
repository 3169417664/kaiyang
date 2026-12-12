# acg-faka 3.8.5 下单金额边界 阴性结论（已实测）

## 源码链（app/Service/Bind/Order.php）
```
trade(): $num = (int)$map['num'];              // :607
         if ($num <= 0) throw "至少购买1个";    // :632
         $amount = $this->valuation($commodity,$num,$race,$sku,$cardId,$coupon,$userGroup); // :762

valuation(): if ($num <= 0) throw;              // :163 二次兜底
             $price = new Decimal($group?memberPrice():$commodity->price, 2); // :169
             if (isset($cfg['category'][$race])) { $price = new Decimal($_race[$race],2); } // :178 race 覆盖
             foreach sku: if (is_numeric($v) && $v>0) $price = $price->add($v);   // :213 只增不减
             return $price->mul($num)->getAmount();                                // :290

// :926-945 amount<=0 分支
if ((float)$order->amount < 0) throw "商品价格配置异常";
if ($this->commodityHasPositiveValue($locked) && (empty($coupon_id) || bccomp(valuation(...,null,...),"0",2)<=0)) throw "商品价格配置异常";
$order->amount = "0.00";  $secret = $this->orderSuccess($order);

// :522 commodityHasPositiveValue()
if ((float)$commodity->factory_price > 0 || (int)$commodity->shared_id > 0) return true;
if ((float)$commodity->price > 0 || (float)$commodity->user_price > 0) return true;
// 再遍历 config 的 category / wholesale / category_wholesale 与 level_price
```

## 线上实测（POST /user/api/order/trade，匿名，Host/Referer 同域，串行 ≥5s）
| # | num | 响应 |
|---|---|---|
| 1 | `0` | 200 / 35B / md5 4cff7e6d6c9aff28aa4e09014c878b1c `{"code":0,"msg":"至少购买1个"}` |
| 2 | `-1` | 200 / 35B / **同 md5（逐字节相同）** |
| 3 | `0.5` | 200 / 35B / **同 md5**（`(int)"0.5"=0` 截断） |
| 4 | `[]` | 200 / 44B / md5 f3e8b9501b1ca15675e04a815e84243b `{"code":0,"msg":"SKU 参数格式不正确"}` |

四发均未建单：无 tradeNo / 无 amount / 无 data.secret。

## 前置：商品 64 的 config 为空 ⇒ race/sku 天然无效
`GET /user/api/index/commodityDetail?commodityId=64` → `price=2.5, user_price=2.5, config=[]`（无 category / sku / wholesale）。
config 为空时 `isset($cfg['category'][$race])` 恒假、sku 循环零项 ⇒ race/sku 传任何值都不进价格计算，**唯一影响金额的参数只有 num**。

## 判据用法（可复用 oracle）
- `{"msg":"至少购买1个"}` 35B → num 已进入 `(int)` 转换并命中 ≤0 守卫；
- `{"msg":"SKU 参数格式不正确"}` 44B → 参数整形层拒绝（非业务层）；
- 两档文案稳定可分，可作为「某参数是否进入业务逻辑」的判别器。

## 结论边界
本路线为**参数无关、数据相关**：只有「商品自身所有价档（price/user_price/factory_price/config 三档/level_price）全为 0」时，amount≤0 才可能成立。因此正确顺序是先枚举商品价档，再谈 num 边界；盲投 num 在正价商品上零收益。