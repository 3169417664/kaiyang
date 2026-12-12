include/include.php 授权插件混淆管线（Python 去混淆）:
外层: data=concat(b64字面量) → rot13 → b64decode → XOR(key24) → gzinflate → eval
内层: b64decode → XOR(k12) → XOR(k16) → b64decode → gzinflate → eval
k24/k12/k16 均为 $var=base64_decode('短b64') 形式从同文件提取。

解出后的授权逻辑:
- _auth_seed() = 'admin' . siteurl(2,2)   // strrev('nimda')='admin'
- _auth_digest() = strtoupper(substr(md5(seed),0,16))
- 授权码 = 上式，可离线生成；check_b() 对 FILTER_VALIDATE_IP 的 host 直接 true
- 门条件（仅护 ajax_theme/ajax_apply/ajax_link）:
  if ((!isset($_GET['submit']) || $_GET['submit']!='check_update') && lc($conf)) { exit(code:-2 ...) }
  → ?submit=check_update 即绕过授权门（实测：-2 报错变成 islogin 跳转）
- console=list / console=update 为 include.php 提供的未鉴权出口
- 前置限制: ajax 顶部 $islogin(member.php sid=md5(admin_user+admin_pwd) DB存储值) 先于 switch，绕授权门≠进后台