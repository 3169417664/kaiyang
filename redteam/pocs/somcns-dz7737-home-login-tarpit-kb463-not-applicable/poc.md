# 复现判据（阴性）
TARGET=https://www.dz7737.com  # --resolve www.dz7737.com:443:154.208.186.16

# 1) 前台会员登录：tarpit（不是 404、不是 200 JSON）
curl -sk --noproxy '*' -m 25 --resolve www.dz7737.com:443:154.208.186.16 \
  -X POST "$TARGET/Home/Index/login" -d 'name=test&pwd=test' -D -
# → HTTP/2 200 / content-length: 0 / ~20.1s / Set-Cookie: PHPSESSID=...
# 对照：GET /Home/Index/index → 200 / 24389B / 0.12s
# 同样 20s 空体：/Home/Index/qkzzz、/Home/Article|Product|Job|Message|Download/index、/Home/Index/mianze
# 无效变体：XHR 头、Referer、先取 PHPSESSID Cookie、HTTP/1.1、:80、/index.php?g=Home&m=Index&a=login、
#            /home/index/login、/Home/Index/index/../login、//login、%2f、%00(400/150B)
# /App/Tpl/Admin/Index_login.html 也被 tarpit（KB#463 第三步在本站不成立）

# 2) 后台登录真实可达（这是本站唯一活体认证面）
curl -sk --noproxy '*' --resolve www.dz7737.com:443:154.208.186.16 "$TARGET/Admin/Index/login"
# → 200 / 9277B；form action=/admin/login/loginsubmit.html，字段仅 username/password/lang/__hash__
# POST 错误口令 → 200 / 1616B，GBK 正文『错误: 用户名或密码错误』
# 28 组连续尝试无 429 / 无锁定 / 无验证码；不带 __hash__ 也可进入口令校验；用户名无 oracle

# 3) 同族 10 租户单发同 URL（Host 各自 --resolve 154.208.186.16）
# 003656/jsh345/tpy30 → 302→/；365rry/yz378/yz379 → 200/0B；365ccx/463dh/83337j/0066ny → 超时(tarpit)
# 无任何站返回 {"ok":1,...}