## 判据
- show-search-dealer-list 无 Cookie/Token 返回 200 且含全量 dealer；
- show-topn-users?dealer_id=<任意> 无认证返回 code:0 + 用户财务字段；
- dealer_id=99999999 返回空数组（仅按 id 直查，无归属校验）。

## 实测数据（www.easicoin.io, 2026-11-18）
- 332 dealer / 1063 唯一用户 / 持仓 3,079,292 USDT / 盈亏 1,425,398.17 / 607 头像；
- 私密区：默认列表 286，PRIVATE_AREA 42（831/95/771），关联 143 人，仅私密可见 152 人，持仓 726,116 USDT。

## 采集脚本要点
逐 dealer 请求，间隔 0.15s；TLS 瞬断（UNEXPECTED_EOF_WHILE_READING）用 curl 重试即可；按 user id 去重并累加 dealers 列表。