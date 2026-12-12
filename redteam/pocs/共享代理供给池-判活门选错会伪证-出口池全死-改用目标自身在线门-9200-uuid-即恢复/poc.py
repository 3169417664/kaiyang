关键点摘要（完整脚本见任务目录 i16908s/supply6.py）：
- 判活门 = hop2 CONNECT 目标:9200 → 200 → CRLF → `GET /_cat/indices?v` → 必须 200 且体含固定 uuid（如 a71bb1hv）。
- hop1 头序：Proxy-Connection: Keep-Alive 在 Proxy-Authorization 之前。
- 并发 8、hop1 超时 3s、hop2 8s、单批 240、单批 ≤170s。
- PASS 写 `host:port\tepoch`，每 20 条 publish 一次（.tmp + os.replace，读 <300s 合并，不清空）。
- 按源计量 + 每批 5 条自检（<4/5 换源）。
- 命中率参考：CN 段列表 7~26%，all_cand 2.5%，https 协议族列表≈0；二次 CONNECT 失败占比 66%。
