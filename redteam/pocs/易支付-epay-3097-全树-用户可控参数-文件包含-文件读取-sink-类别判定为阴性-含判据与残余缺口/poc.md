审计同版本 epay 时按此清单直接对照即可跳过：
1) api.php?s= → includes/lib/ApiHelper.php:16 正则 /^(.[a-zA-Z0-9\_]+)\/(.[a-zA-Z0-9\_]+)$/ ，类名限字母数字下划线，不能 ../ 也不能 php://filter。
2) pay.php → Plugin::loadForPay：正则 /^(.[a-zA-Z0-9]+)\/([0-9]+)\/$/，第二段纯数字；$plugin 取自 pre_channel.plugin（DB）。
3) Plugin.php 七处 include（28/159/189/215/250/277/294）= PLUGIN_ROOT.$plugin.'/'.$plugin.'_plugin.php'。
4) Payment.php:88/137 = PAYPAGE_ROOT.$result['page'].'.php'，plugins 全目录 grep "'page' =>" 无变量形式。
5) 各插件 notify/证书分支 require PLUGIN_ROOT.$channel['plugin'].'/inc/config.php'（DB 字段）。
6) includes/autoloader.php:24-27 用 $className 拼路径，类名入口受 1/2 的正则约束。
7) 【本轮已闭合，原「残余缺口」】根目录 index.php:13 `include $loadfile;`（$loadfile=\lib\Template::loadDoc($_GET['doc'])）与 :39 `include $loadfile;`（$loadfile=\lib\Template::load($mod)）：
   - loadDoc：Template.php:42 正则 /^[a-zA-Z0-9\_]+$/ → :43 TEMPLATE_ROOT.'default/doc/'.$name.'.php'，目录与 .php 后缀硬编码，不使用 $conf['template']。
   - load：Template.php:25 同一正则 → :26 TEMPLATE_ROOT.$conf['template'].'/'.$name.'.php'，$name 受白名单，$conf 来自 pre_cache/pre_config 表，零会话不可写。
   - 线上判据（pay.bei-bei.com，4 发 GET）：?doc=index → 200/11025B 文档页；?doc=../../includes/common → 200/5B `error`（正则闸）；?doc=php://filter/convert.base64-encode/resource=index → 200/5B `error`；?doc=zzq7xk3v9m2p → 200/23B `Document file not found`（file_exists 闸）→ 两闸独立、零泄露。
路线判否：$name 不可能含 '.' '/' '\\' ':' '%' 或 NUL（trim 先剥 \0），故 ../ / ....// / php://filter / data:// / phar:// / 截断 全部在 file_exists 之前死掉；参数不进目录段（目录硬编码），因此也不存在绕前缀的余地。
二阶面（非零会话，勿混算）：admin/ajax.php:113-129 `foreach($_POST as $k=>$v) saveSetting($k,$v)` 可写任意 pre_config 键（含 template）；若拿到 admin 会话，$conf['template'] 变为可控 → Template::load 的目录段可操纵，但 $name 仍卡白名单，且需命中已存在的 <template>/<name>.php，落点仍受限。
附带写面线索（未验证）：plugins/hnapay/hnapay_plugin.php:663 file_put_contents(ROOT.'assets/uploads/'.$bizParam['orderid'].'.png', ...)；plugins/wxpayn/wxpayn_plugin.php:766/959 同类；install/index.php:93 file_put_contents($databaseFile,$config)。