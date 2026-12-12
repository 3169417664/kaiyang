实测记录（aivora, 2026-11-09）：
- /verify 是 GET：captcha_id + client_type=web_mobile + lot_number + payload + process_token + payload_protocol=1 + pt=1 + w(b64 密文作答) + td(gzip+b64)，URL 约 3.2KB。
- 失败回包：{"status":"success","data":{"lot_number":"<同一 lot>","result":"fail","fail_count":N,"payload":"<新 payload>"}}
- 21 组 (0,1,2)…(2,5,8) 全 fail，fail_count 1→21 无锁，节奏 4.2s/枪。
- 同 lot 6 张网格图 md5/字节/meanAbs 全不同（48168/46756/46626/41181/52711/43514 字节），6 张剪影 sprite 6692/5456/3805/2876/10712/2929 字节全不同 ⇒ 整题重随机。
- 修正 finding#86 类结论：fail_count 累加为真，"同一 lot 内答案固定、C(9,3)≈20 枪必中"为假，不可跨靶标套用。