## 结论（阴性，勿再重试）
桌面线会员注单接口【无 IDOR/排除性】：/BettingList/getUncheckBetList、getBetChecked、BetDetailJson、HistoryBetLists 均为**会话作用域自读**，account / installNo / userId / qsdate / scode 等对象参数被服务端**完全忽略**。用不存在的账号做洁净 oracle 仍返回本人全部注单 → account 选择器无效。会员区 JS 无撤单/改单写入接口，「改他人注单方向」在此攻击面不成立。

## 前置条件
1. 有效会员账号 + 已绑定 TOTP secret（本地 RFC6238 推 mfacode）。
2. 干净出口代理（TW 网关，sid 可换 IP）。
3. 登录后**同一脚本内立即发请求**（账号单会话，避免并发 watcher 每 5min 重登抢占 session）。
4. 登录：POST /Member/AjaxLogin body: account=<u>&password=<p>&code=<OCR识别的4位图验证码>&mfacode=<TOTP> → 200 {"State":1,"Msg":"登录成功!"}；遇「登陆过于频繁」等 ~65s。

## 复现步骤与判据
1) 基线（会话自读）：
   POST /BettingList/getUncheckBetList body: installNo=&startIndex=0&rows=50&sort=&order=
   → 200 ~1664B，betList 仅本人未结注单，total=2。响应无 account 字段。
2) 对象参数篡改（篡改时保证注单数稳定不变，避免注单数漂移干扰比对）：
   body 加 account=mp555 / admin / test001 三发 → 全部 200 与基线逐字节相同。
   body 加 installNo=2026318 / 2026317 / 1 → 全部与基线相同 → installNo 不作过滤条件。
3) 洁净 oracle（判定 account 选择器无效的关键一步，推荐作为通用手法）：
   body 或 query 加 account=zzz_noexist_999（不存在的账号）→ 仍 200 返回**本人全部注单**（7199B betList=10）。若 account 真被用作查询条件，不存在的账号应返回空列表或报错；返回本人注单即证明参数被忽略。
   loginId=zzz_noexist_999（query）→ 同样返回本人注单。
4) 姊妹接口均同样阴性：
   getBetChecked（含 account=admin / installNo=2026318）→ 200 betList=0（与基线一致）。
   BetDetailJson（qsdate/installNo/scode 变体）→ 200 betList=0。
   /Member/info?tab=info 与 tab=account → 200 相同（66447B）。
   GetDuplexDetail?betId=…（本人/篡改尾号/垃圾"1"）→ 均 200 total:0（DuplexType=0 无归属 oracle）。
5) 匿名访问 getUncheckBetList → 200 登录页 → 强制登录态（越权无未授权入口）。

## 判定成立的逻辑
不存在账号作 oracle 是比「篡改成他人真实账号」更强的阴性证据：不需要知道他人账号，若服务端消费 account 参数，不存在的账号必然导致空/错响应；返回本人全量注单 ⇒ 参数被服务端丢弃、查询按会话身份执行。

## 失败/推翻条件（何时此阴性失效）
- 用【他人真实账号】登录后 getUncheckBetList 返回非本人注单；
- account 参数使响应变为他人注单。
出现任一即本判定被推翻，需重新评估。

## 常见失败原因
- 会话被并发 watcher 抢登 → 请求变 302/登录页；务必登录后同脚本立即连发。
- 验证码 OCR 失败或 TOTP 时钟漂移 → 登录 -1；本地 RFC6238 推码即可。
- 注单数在探测期间自然变化 → 响应体字节比对失真；篡改前后用同一时间窗快照比对。

## 关联
同目标移动线 /Mobile 阴性判据见条目 7249（mm555-9299967204-xy8-移动线-mobile-独立登录面地图与-idor-sqli-阴性判据）；本条为桌面线 /BettingList 的独立验证与洁净 oracle 强化版。