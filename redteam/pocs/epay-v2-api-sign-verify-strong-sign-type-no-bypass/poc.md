# 易支付 V2 API 签名校验面：已证否的 14 条旁路路线

## 一句话结论
`/api/<module>/<func>` 走 `ApiHelper::load_api → ApiHelper::verify → ApiHelper::api_verify → Payment::verifySign`，
只有 **RSA / 非RSA** 两条验签分支，**没有"跳过验签"分支**；MD5 侧是 `===` 严格比较。
用 sign_type 混淆、空 key、参数注入、类型混淆、GET/POST 双传全部打不穿。

## 源码结构（判据来源，务必先读源码再打）
```php
// ApiHelper::load_api
if(in_array($class.'/'.$func, self::$exclude_list)) $classname::$func();   // 免验签仅这三条
else { self::verify(); $classname::$func(); }

// ApiHelper::verify
if(isset($_POST['pid'])) $queryArr = $_POST; else throw new Exception('未传入任何参数', -4);
$pid = intval($queryArr['pid']);                       // 数组会被 intval 归一
$userrow = $DB->getRow("SELECT ... FROM pre_user WHERE uid='{$pid}' LIMIT 1");
if(!$userrow) throw new Exception('商户不存在！');
if($userrow['status']==0) throw new Exception('商户已被封禁');
self::api_verify($userrow, $queryArr);

// ApiHelper::api_verify
if($userrow['keytype'] == 1 && $queryArr['sign_type'] != 'RSA') throw new Exception('该商户只能使用RSA签名类型');
if(empty($queryArr['timestamp'])) throw new Exception('时间戳(timestamp)字段不能为空');
if(abs(time() - $queryArr['timestamp']) > 300) throw new Exception('时间戳字段不正确，请检查服务器时间');
$sign_type = $queryArr['sign_type'] ? $queryArr['sign_type'] : 'MD5';
if(!\lib\Payment::verifySign($queryArr, $userrow['key'], $userrow['publickey']))
    throw new Exception($sign_type.'签名校验失败');      // ← 文案前缀是【请求值回显】

// Payment::verifySign
if(!isset($data['sign'])) throw new Exception('缺少签名参数');
$sign_type = $data['sign_type'] ? $data['sign_type'] : 'MD5';
if($sign_type == 'RSA'){                               // 严格等于大写 RSA
    $pkey = openssl_pkey_get_public(base64ToPem($publicKey,'PUBLIC KEY'));
    if(!$pkey) throw new Exception('签名校验失败，商户公钥错误');
    return openssl_verify($signStr, base64_decode($data['sign']), $pkey, OPENSSL_ALGO_SHA256) === 1;
}
return self::makeSign($data, $md5key) === $data['sign'];   // ← 严格比较
```

## 五条判读陷阱（这是本条负面情报最值钱的部分）
1. **`{"code":-3,"msg":"none签名校验失败"}` 不代表服务端有 none 分支。** 文案 = `$sign_type.'签名校验失败'`，
   sign_type 是请求里传来的字符串。收到 "RSA2签名校验失败" 只能证明你传了 RSA2，不能证明走了 RSA2 逻辑。
   要看分支，改看 **"签名校验失败，商户公钥错误"**（只有 RSA 分支且公钥解析失败时才出现）或
   **"该商户只能使用RSA签名类型"**（只有 keytype=1 且未传 RSA 时才出现）——这两条才是分支专属文案。
2. **`$queryArr = $_POST`**：GET 参数不进签名串。GET 传 sign_type=RSA、POST 传 MD5 时，生效的是 POST。
3. **`sign`/`sign_type` 在签名串里被剔除**：所以改 sign_type 本身不改变待签名串，分支混淆类变体注定停在验签失败。
4. **`$exclude_list` 只有 `pay/submit`、`pay/create`、`complain/image`**，且 in_array 比的是正则
   `/^(.[a-zA-Z0-9\_]+)\/(.[a-zA-Z0-9\_]+)$/` 解析出的规范名。想靠 `s=Transfer/balance` 之类命中 exclude 是不可能的
   （class 段首字符是任意字符，但 `Transfer/balance` 不等于三条中任何一条）。
5. **`intval(pid)`**：`pid[]=1000` 会退化为 pid=1，别把它读成"1000 不存在"。

## 实测矩阵（fe.i6ls.com，16 发，零 Cookie，直连，3.6s 串行）
| # | 变体 | 结果 |
|---|---|---|
| b1 | pid=999999 + 32*0 + MD5 | 200 / 38B / `商户不存在！` |
| b2 | pid=1000 + 32*0 + MD5 | 200 / 41B / `MD5签名校验失败` |
| v01 | 省略 sign_type + md5(空key) | 200 / 41B / 同 b2 |
| v02 | sign_type='' + md5(空key) | 200 / 41B / 同 b2 |
| v03 | sign_type=none | 200 / 42B / `none签名校验失败`(回显) |
| v04 | sign_type=NONE | 200 / 42B / `NONE签名校验失败`(回显) |
| v05 | sign_type=md5 | 200 / 41B / `md5签名校验失败`(回显) |
| v06 | sign_type=RSA2 | 200 / 42B / `RSA2签名校验失败`(回显) |
| v07 | sign_type=HMAC | 200 / 42B / `HMAC签名校验失败`(回显) |
| v08 | sign_type=rsa（pid=1001） | 200 / 41B / `rsa签名校验失败`(回显)——未进 RSA 分支 |
| v09 | md5(signStr + '1000') | 200 / 41B / 同 b2 |
| v10 | key=32*0 作请求参数注入 | 200 / 41B / 同 b2 |
| v11 | sign[]=数组 | 200 / 41B / 同 b2 |
| v12 | sign=0e0 | 200 / 41B / 同 b2 |
| v13 | GET sign_type=RSA + POST sign_type=MD5 | 200 / 41B / 同 b2 |
| v14 | RSA 正控（pid=1000，sign=AAAA） | 200 / 41B / `RSA签名校验失败`（**未**出现"商户公钥错误"→ 公钥可用、RSA 分支在跑） |

全部零 `code:0` / 零 `available_money` / 零 `transfer_rate` / 零 429 / 零 EdgeOne 拦截。

## 复用方式（省发数）
- 同模板实例上，`api/transfer/balance` 与 `api/merchant/info` 同属强制验签路径，**结论可直接复用，不要重复投发数**。
- 时间戳窗口 ±300s 必须先校时（对比响应 `Date` 头），否则整批假阴性。
- 必须 `curl -sk --noproxy '*'` 直连；走平台代理会 TLS EOF。
- 每入口 ≤50 发、串行 ≥3.5s，只做点值，不做字典。

## 证伪条件
- 若某变体返回 `{"code":0,...}` 或出现业务字段（available_money/transfer_rate/money）→ 上述结论即被推翻，立刻按 critical 上报。
- 若 RSA 正控复现出「签名校验失败，商户公钥错误」→ 说明该实例 pid 未配公钥，RSA 分支实际不可用，需重新评估 keytype 判定。

## 影响与边界
本条为**已证否**记录：零凭据读余额的旁路不存在。未取得任何商户密钥、余额、订单数据，未调用转账/提现接口。