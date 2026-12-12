离线查询思路（绕开 API 后端）：
1) 每个采集期有 cc-index/collections/<C>/indexes/cluster.idx（约 100MB），是【文本】索引，每行：
   "<urlkey> <timestamp>\t<cdx-NNNNN.gz>\t<offset>\t<length>\t<lineno>"
   urlkey 是 SURT 形式且点换成逗号：https://example.com/ → "com,example)/"；子域 → "com,example,www)/"
2) 用 HTTP Range 对 cluster.idx 做二分（每次取 64KB 窗口），找到最后一条 key <= 目标 的条目
   注意：必须校验「下一条 key > 目标」，否则块不覆盖目标区间（天真二分容易落早一个块）
3) 读该条目指向的 cdx gz 块 [offset, offset+length) 并 gzip 解压，得到该 key 区间的 CDXJ 记录，
   grep 前缀即为该域（含子域）的全部捕获；0 命中且有覆盖 = 该期零收录（等价于 API 的 404 No Captures）
4) 取 WARC 正文：记录里的 filename/offset/length 直接去 data.commoncrawl.org/<filename> 做 Range 取，gunzip 即得原始 HTML
5) 必做双向对照：同一块内查一个已知存在的相邻 key（应大量命中），否则无法区分「零收录」与「区间没覆盖」

可复用脚本要点（curl 子进程比 python-requests 稳，直连 IPv6 不依赖平台代理）：
  size: curl --noproxy '*' -6 -r 0-0 -D - -o /dev/null URL  →  content-range: bytes 0-0/TOTAL
  window: curl --noproxy '*' -6 -r <start>-<end> URL
  key 比较用 ASCII 字符串序；"app,openbtc" 落在 "app,open-gpt" 与 "app,openhaus" 之间（'-'=45 < 'b'=98 < 'c'=99 < 'h'=104）
