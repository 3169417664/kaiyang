mnemonic PDNS API: https://api.mnemonic.no/pdns/v3/<domain>  （无 key，limit=25/页，返回 query/answer/rrtype/times/firstSeenTimestamp/lastSeenTimestamp）
rapiddns: https://rapiddns.io/subdomain/<domain>?full=1
判别要点：
- 记录里 rrtype=a 且 answer 不在 CDN 段（CF 104.16-31/172.64-71/188.114.96-111/162.158/173.245/103.21-22/141.101/108.162/190.93/197.234/198.41，或 2606:4700::）= 历史源站候选。
- lastSeenTimestamp 早于 CDN 化时间 ⇒ 该 IP 是 CDN 前的源站。
- 候选必须实测：https://<IP>/<path> + Host 头 + SNI=none；http://<IP> 在本环境不可信（TUN 按 Host 劫持）。
- 若全部超时/拒连：区分「下线」与「出口被墙」需换出口（VPS/proxy），单一出口不能下否证结论。