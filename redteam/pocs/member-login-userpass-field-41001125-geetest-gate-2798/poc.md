【③ 登录终判（siteCode 2798, 2026-11-09, 5 发 live + 离线 chunk 逐字）】

member/login 口令字段真名 = **userpass**（不是 password、不是 passwd）；账号名键 username 或 account 均被接受；loginType=1 为账号口令登录（cg 枚举 Account=1/Phone=2/Email=3/PhonePass=4/EmailPass=5/PhonePassCode=6/EmailPassCode=7）。

校验顺序（与 KB#589 siteCode 1932 结论同构）：
① DTO 必填门（2006「os_type为必填字段」）→ ② 图形点选 GEETEST 门（41001125, msg=captcha_id 常量）→ ③ 口令比对（本轮未及，被②挡住）

【逐发证据】
· {"username":"zzqa1bcde","userpass":"Zq123456","loginType":1} → 200/84B {"errorCode":41002006,"code":2006,"msg":"os_type为必填字段"}（离开历史假阴性 1128）
· {"account":"zzqa1bcde","userpass":"Zq123456","loginType":1} → 逐字节同构（account/username 双键均可）
· /hall/api/member/agent/login 同体 → {"errorCode":41032006,"code":2006,"msg":"os_type为必填字段"}（agent 分支前缀不同、DTO 门相同）
· +os_type:3, clientType:5 → 200/94B {"errorCode":41001125,"code":1125,"msg":"62c528ead784206de7e6db17765b9ac0"} ← GEETEST 门
· 再堆 loginId/deviceHash/networkType/version/domain/platformType/operationId → 66B {"code":2006,"msg":"参数异常"}（多塞字段被 DTO 拒，最小体才是正解）

【利用链定位】零凭据造号（promote/batchCreateAccount，finding#540）→ member/login：字段/语态/os_type/clientType 全部对齐后仍被 41001125 图形门钉死。「可造号不可登录」结构性关闭。

【离线还原要点】
· 登录封装：eL = HI()? `/api/member/agent/login` : `/api/member/login`，data={...isP2aParamsByChannel,...userLoginBasePayload,networkType,version:9,...e.data}，crypto:{contentType:'json'}（chipher 语态）
· payload 构造：s={account:<platformId>, userpass:<passwd>, loginType:cg.Account}
· 41001125 msg = 62c528ead784206de7e6db17765b9ac0 = 站点 homeGetSysInfo.geetest_captcha_id.login 静态常量（可零凭据从 /hall/api/backstage/system/status 读到；与 KB#589 报的 1124 固定 challenge id 同型）

【脚本】step_login_final.py / step_login_final2.py；原始回显 raw_*.txt + hdr_*.json + loginfinal{,2}.json 于 /root/artex/data/tasks/150/i28787/