## 结论
mm555 白标盘两条源站 216.250.97.6（9299967204-xy8 / 30107071-xy8 所在机）与 216.250.96.42（yyl3 所在机）的 1433/1431/3306/6379/14330 全部「Connection refused」，14+ 国节点一致；443 同机对照正常。→ DB（MSSQL/Redis）未对公网暴露；i2908 泄露的 User ID=bitop;Pwd=bitop123 无端口可投（未验证，非否证）。

## 过程要点
- #3610 交付的 4 条 KH 住宅 SOCKS 出口在 12:26Z 前后全部 TCP 超时（已死）。
- 自建 570 条 SOCKS（proxifly KH/TH/VN/ID/MY）+ 741 条 HTTP 候选：SOCKS4 回 0x5b；SOCKS5 180.93.102.159:40002 为「假成功」代理；HTTP 代理 200 后 504；TTL 仅数分钟。
- 最终用 check-host.net 的 check-tcp / check-result API 拿到多国一致结论，并用 443 阳性对照自证方法与数据有效。

## 原始产物
/opt/artex/data/tasks/23/i3621/：SUMMARY.md、lists/ch_batch.log、lists/ch_res_1.json、lists/tds1433_run.log、lists/port1433_1.tsv、chcheck.py。