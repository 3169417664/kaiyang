# Epay 上游源码树「反序列化 / 代码执行 / 写文件」sink 阴性普查

结论：无可升级为 RCE 或落马的零会话可控输入点。扫描方式为离线逐行只读（grep + 自写 Python 方法体配平），0 发包。

## 一、经典 RCE sink：全树 0 命中
- `eval(` = 0
- `assert(` = 0
- `create_function(` = 0
- `preg_replace` 带 `/e` 修饰符 = 0
- `call_user_func` / `call_user_func_array` = 0（动态调用一律走 `$classname::$func()` 反射形式，$classname 由 $channel['plugin']（DB 字段）或插件目录名决定）

## 二、OS 命令执行：0 处
`system|exec|passthru|shell_exec|popen|proc_open` 的命中全部是 PDO 的 `$DB->exec("UPDATE/INSERT ...")`：
- includes/lib/Payment.php:309/322/347/501/514
- includes/lib/Cache.php:18/40/44/48
- includes/lib/PdoHelper.php:26-28/231/249
- includes/functions.php、admin/*、RiskCheck.php、Channel.php 等

## 三、反序列化：26 处，实参全部来自 DB / 缓存 / 上游响应
| 位置 | 实参来源 |
|---|---|
| includes/lib/Payment.php:647 | pre_order.ext（`SELECT ext FROM pre_order WHERE trade_no=:trade_no FOR UPDATE`） |
| includes/lib/MsgNotice.php:25/32、cron.php:76、user/editinfo.php:211/339、user/ajax2.php:79/793 | pre_user.msgconfig / pre_user.print_config |
| plugins/yinyingtong/yinyingtong_plugin.php:612/670 | pre_order.ext |
| includes/lib/Cache.php:24 | pre_cache 表 k='config' |
| includes/functions.php:618 | pre_cache 表 k='reg_'.$trade_no |
| plugins/yinyingtong/inc/GcoinClient.php:67 | 上游网关响应 |
| admin/set.php:1579/1585/1748/1783、admin/set_wxkf.php:15/21、admin/set_totp.php:51、admin/ajax.php:50/105 | 后台会话回读的 errmsg / 统计缓存 |
| includes/lib/wechat/WechatAPI.php:130、includes/lib/ocr/BaiduOcrService.php:157 | pre_cache 表 |

写入侧复核（关键）：
- `Payment::lockPayData()` 是业务侧唯一的 serialize 写入点：`$DB->update('order', ['ext'=>serialize($data)], ['trade_no'=>$trade_no])`，其中 `$data = $func()` 为插件闭包返回值，实际取值形如 `$result['credential']` / `$result['qrCode']`（上游网关响应字段）。
- `user/ajax.php:325` `$CACHE->save('reg_'.$trade_no, $cacheData, 3600)`：trade_no 由 `date("YmdHis").rand(11111,99999)` 服务端生成，$cacheData 只含经校验的 email/phone/pwd 与 `$_SESSION['invite_uid']`。
⇒ 不存在「用户可控数据 → serialize → unserialize」闭环。

## 四、魔术方法（gadget 面）：无可用链
业务代码（排除 vendor / qrcodedecoder）共 92 个魔术方法，90 个是 `__construct`；有业务语义的仅：
- includes/lib/PdoHelper.php:434 `__get`、:439 `__destruct`
- includes/lib/Ip2Region.php:42 `__destruct`

无 `__wakeup`、无 `__toString`、无 `__call`/`__callStatic`。

## 五、XML：无 XXE 加分项
- 17 处 `simplexml_load_string` + 1 处 `DOMDocument`（plugins/jdpay/inc/common/XMLUtil.php:10，用于构造请求不解析外部输入）。
- 全树 LIBXML 常量只有 `LIBXML_NOCDATA` 与 `LIBXML_VERSION < 20900 && libxml_disable_entity_loader(true)`，**无一处 LIBXML_NOENT** ⇒ 外部实体不加载。
- 唯一零会话请求体直达点：`plugins/fuiou2/fuiou2_plugin.php:462` `simplexml_load_string(urldecode($_POST['req']))`，可经 `GET/POST /pay/notify/{pre_channel.id}/` 到达（$func=notify 零参），但无实体加载、解析结果仅进 verifySign 验签，失败返回 '0'，无回显无外带。
- 其余 simplexml（heepay 5 处、hnapay、swiftpass/swiftpass2、leshua、alipayhk、jdpay）实参均为上游 HTTP 响应。

## 六、写文件：路径全部固定或不可控
| 位置 | 路径 | 收口 |
|---|---|---|
| lakala_plugin.php:548/589 | `'lakala_log.txt'`（内容 = php://input，可控） | 路径写死 + 需 `$channel['appswitch']==1` |
| sandpay_plugin.php:154/378/428/487/512/536 | `PAY_ROOT.'logs/'.date('Ymd').'.log'` | 路径只由日期决定 |
| wxpayn_plugin.php:766/959 | `ROOT.'assets/uploads/'.$file_md5.'.pdf'` | 文件名为响应体 md5 |
| hnapay_plugin.php:663 | `ROOT.'assets/uploads/'.$bizParam['orderid'].'.png'` | 方法需 (channel,bizParam) 双参，零参反射不可达 |
| kuaiqian/inc/CryptoProcessor.php:72/96/123/148、douyinpay/inc/BaseService.php:138 | 配置/内部变量拼接 | 需双参方法或后台 |
| admin/login.php:61、install/index.php:93/133 | 后台/安装器 | 非零会话 |

另：无 `fopen` 写模式、无 `fwrite`、无 `rename`、无 `chmod`、无 `move_uploaded_file` 于业务代码。

## 七、零参反射分发面（Plugin::loadForPay）的确定性边界
pay.php:3 `$s=$_GET['s']` → `Plugin::loadForPay($s)` → 正则 `/^(.[a-zA-Z0-9]+)\/([0-9]+)\/$/` 取 $func → `loadClass()` 内 `$classname::$func()`，无方法白名单（上游原版）。
对该面可调到的范围做了穷举（63 插件、零参 public static 方法 → 方法体 sink 特征匹配）：
- `alipayd::appgw` / `alipaysl::appgw` 的 "exec" 实为 `$DB->exec("INSERT INTO pre_alipayrisk ...")` 且整段在 `/* */` 注释内，前置还有 `$aop->check($_POST)` 支付宝验签 ⇒ 非命令执行。
- 5 个 `mapi`（epay/epayn/duolabao/xunhupay/zhangyishou）的 `self::$typename()`：$typename = `$order['typename']`，来自 pre_order LEFT JOIN pre_type 的 DB 字段（订单存在时才赋值），非用户可控。
- notify/webhook/return/ok 系列：零参可达，但体内 sink 要么前置验签（fuiou2/lakala/sandpay/yinyingtong/leshua/alipayg），要么只读 php://input 后交上游校验。
- transfer_proof / transfer_query / balance_query 类（wxpayn:741、hnapay:663 等）为双参方法，零参反射会抛 ArgumentCountError，函数体零执行。
⇒ 该面最强只到「按 DB 字段分发到零参业务方法」，未出现「零参 + 可控实参 + 危险 sink」组合。

## 八、可复用命令
```bash
ROOT=<源码树根>
# 1) 经典 RCE sink（预期全空）
grep -rn --include=*.php -E "[^a-zA-Z_]eval[[:space:]]*\(|[^a-zA-Z_]assert[[:space:]]*\(|create_function[[:space:]]*\(|call_user_func(_array)?[[:space:]]*\(|preg_replace[[:space:]]*\(.*/[a-zA-Z]*e[a-zA-Z]*['\"]" "$ROOT" | grep -v '/vendor/'
# 2) OS 命令（预期只命中 PDO $DB->exec）
grep -rn --include=*.php -E "[^a-zA-Z_](system|exec|passthru|shell_exec|popen|proc_open)[[:space:]]*\(" "$ROOT" | grep -v '/vendor/'
# 3) 反序列化读/写两侧
grep -rn --include=*.php "unserialize[[:space:]]*(" "$ROOT" | grep -v '/vendor/'
grep -rn --include=*.php "[^a-zA-Z_]serialize[[:space:]]*\(" "$ROOT" | grep -v '/vendor/'
# 4) 写文件
grep -rn --include=*.php "file_put_contents[[:space:]]*(" "$ROOT" | grep -v '/vendor/'
# 5) gadget 面
grep -rn --include=*.php -E "function __(destruct|wakeup|toString|call|callStatic|get|set|invoke)\s*\(" "$ROOT" | grep -v '/vendor/'
```

## 九、仍值得走的邻接面（不在本结论内）
1. `index.php:13/39 include $loadfile`，$loadfile 由 `Template::loadDoc($_GET['doc'])` 决定 → 需复核 Template 白名单与路径穿越。
2. `ApiHelper::$exclude_list` 免签名三接口：`pay/submit`、`pay/create`、`complain/image`。
3. `/pay/` 反射分发面（func 无白名单）已由既有 finding 覆盖；其零参 notify 类方法的线上可达性与 `$channel['appswitch']` 开关状态未做线上标定。
4. `includes/lib/api/Complain.php` 的 image 上传/读取面与 `assets/uploads` 落盘目录联动，是潜在「写→读」组合。

## 十、适用范围
本结论限定于上述源码树版本。线上实例若为二次开发版（既有实例出现过「不支持调用」白名单档、PHP warning 回吐档），sink 面可能不同，需按实例重标。