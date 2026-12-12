# bands.com profile.php POST nonce 判定（阴性收口）

## 请求形状（自建订阅者会话）
POST /wp-admin/profile.php
Content-Type: application/x-www-form-urlencoded

from=profile&checkuser_id=214&action=update&user_id=214&_wpnonce=<update-user_214 nonce>&_wp_http_referer=/wp-admin/profile.php&first_name=PfA24877ctl&last_name=&nickname=pfa24877&display_name=pfa24877&email=pfa24877@fldubai.com&admin_color=modern&admin_bar_front=1&submit=Update+Profile

## 观测结果
| 形态 | 结果 |
|---|---|
| 正确 nonce | 302 → /wp-admin/profile.php?updated=1；GET 回显 first_name=PfA24877ctl（落库） |
| 无 _wpnonce | 403 / 2548B / The link you followed has expired. |
| _wpnonce=deadbeef00 | 403 / 2548B / 同上 |
| B 会话 nonce（update-user_215） | 403 / 2548B / 同上 |
| 三负形态后复访 | first_name 仍为 PfA24877ctl，字段未变 |

## email 改绑确认 token 会话语义
1. 带正确 nonce 把 email 改为自控信箱 → 302 ?updated=1（未即时生效）
2. 新信箱收到「[Bands] Email Change Request」，链接 /wp-admin/profile.php?newuseremail=<32hex>
3. 无 cookie GET → 302 /wp-login.php?redirect_to=...newuseremail%3D...&reauth=1（未消费）
4. 另一自建订阅者会话 + user_id → 500 "Sorry, you are not allowed to edit this user."

## 结论
「CSRF → 受害者 WP email 改绑 → /forgot-password/ 重置链接寄到验证者邮箱 → 接管」链不成立；
newuseremail token 绑定当前用户身份与 edit_user 能力，不能跨会话消费。