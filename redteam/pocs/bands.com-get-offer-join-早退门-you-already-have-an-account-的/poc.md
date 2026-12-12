变体矩阵（mode=reset，每变体独立新口令，随后用原邮箱+该口令打 /login.json）：
1) 原邮箱 -> 200 65182B，无 Set-Cookie，「You already have an account — sign in.」；新口令登录 401 {}。
2) Bands-Pentest-20261110@example.com -> curl 连接层 000（未取得响应，未判定）。
3) bands-pentest-20261110+tag20950@example.com -> HTTP 303 + Location watch.bands.com/checkout/... + wordpress_logged_in_*（用户名 bands-pentest-20261110tag20950）；plus-tag 邮箱+新口令登录 -> 200 customer_id=91254664（新独立客户）；原邮箱+新口令 -> 401。
4) bands-pentest-20261110@example.com. -> 200 早退页（域名尾点被归一化）
5) bands-pentest-20261110@EXAMPLE.COM -> 200 早退页（域名大小写归一化）
6) " bands-pentest-20261110@example.com" -> 200 早退页（首空白被 trim）
对照：原邮箱+原口令 -> 200 customer_id=91225606，证明既有 OTT 口令未被任何变体改写。
注意：vp_get_ts 必须原样提交（含冒号），若先 URL 编码再用 --data-urlencode 会双编码导致「That was quick」。