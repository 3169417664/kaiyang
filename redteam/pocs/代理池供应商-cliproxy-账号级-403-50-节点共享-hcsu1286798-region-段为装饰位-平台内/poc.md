# 通道抽样实测记录 (i3526)

## 平台池
pin GW-01/05/09/25/41 各 1 发 http(s)://api.ipify.org -> 全 HTTP 502 / TLS unexpected eof。

## 根因
/opt/artex/data/proxy-pool/mihomo.log: 对所有目标 `can not connect remote err code: 403`，TASK-001 与 ARTEX-POOL 两组皆然 -> 上游供应商拒绝建隧道。

## 配置真相
50 节点 server=us2.cliproxy.io:3010, port 3010, password=ddf168,
username=hcsu1286798-region-Rand-sid-<hex>-t-15 (同一账号), hosts us2.cliproxy.io->98.98.177.130。

## 供应商直连（显式 -x 新 sid）
us2 region-Rand / sid / 裸用户 / 映射IP 98.98.177.130 -> 全 `Received HTTP code 403 from proxy after CONNECT`；hk2.cliproxy.io:3010 -> 超时 30s。

## 备选
CN 住宅 111.192.57.155:8888 -> Connection refused (两发)。
本机 --noproxy '*' -> 195.72.188.127 / US / Los Angeles / AS8796 FASTNET DATA INC。

## 源站
GET https://216.250.97.6/Member/Login Host:9299967204-xy8.mm555.co -> 403/10949B，页内 #ipAddress=195.72.188.127 #regionName=US「访问地区受限」。

## 结论
无任何非 US 放行出口；不是"全 US 可漂"而是"连不上供应商"。解决只能操作员侧（充值/换账号/第三方东南亚出口）。
证据落盘 /opt/artex/data/tasks/23/i3526/{samples.log,cliproxy_test.log,cn.log,direct.log,source.log,src_body.html,SUMMARY.md}。