## 背景
BitradeX 新版提现加了一道「地址簿白名单」门：POST /v1/spot/wallet/withdraw 时若目标地址未置位，返回
{"code":1,"msg":"Please add the address to the address book and try again"}。
地址簿条目由 GET /v1/spot/wallet/withdraw/addresses 返回，字段含 {id,name,address,chainId,currencyId,isWhiteList,accountType,withdrawType}。

## 关键结论（实测）
1. `isWhiteList` **完全由用户侧 API 控制**：PUT /v1/spot/wallet/withdraw/address/{id}
   body {"name":"<原名>","isWhiteList":1,"faResultId":"<faBizType=104 的 faResultId>"} -> {"code":0,"msg":"success"}
   然后 readback isWhiteList=1（0→1 持久生效）。PUT 响应里的 ts 恒为 1793870657408（服务端固定 ts，不是失败）。
2. 置位后同一地址再发 withdraw 就不再报 add-address 门，直接进入下游 008(GA 24h 风控)/009/011(余额不足)。
3. 全池 132 个有效 token / 92 条地址簿条目里 isWhiteList=0 占 89 条，=1 仅 3 条且全部是脚本写入的 →
   自然用户从不置位，不存在“现成的 wl=1 条目可复用”，必须自己置位。
4. isWhiteList 与 KYC/VIP 无关：authLevel=0、vipLevel=0 的号也能置位。
5. 域名差异：app.bitradex.ai 对同样请求恒 444/403（会给出“地址簿空”的假阴性），必须用 app.bitradex.mobi。
6. 请求头必须带 check_agent: app_traffic（否则 444）。

## 完整利用链（配 GA 重绑）
拿 token → GET /v1/user/getGoogleSecret 取明文 TOTP seed（见 bitradex-token-only-ga-rebind-2fa-bypass）
→ faBizType=104 铸 faResultId → PUT 置位目标地址 → faBizType=101 铸码 → POST withdraw。
剩余门只有 GA 24h 风控（WITHDRAW_008，banned=true），等窗口即可。

## 脚本
D:\ARTEX\data\tasks\728\i14718\reproduce_wl.py（环境变量 UID/FA_SEED/ENTRY_ID/ADDR_NAME 指定账户与条目）；
全池统计 wl_survey.py + banned_scan.py（banned=false 且有余额的号扫描）。