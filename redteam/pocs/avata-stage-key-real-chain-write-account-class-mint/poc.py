签名：X-Signature = sha256_hex( compact_sorted_json({path_url, query_<k>:v, body_<k>:v}) + X-Timestamp(ms) + API_SECRET )；头 X-Api-Key / X-Timestamp / X-Signature。

真实写入（全部为 stage 测试链，对象名带 artex_poc_252 前缀便于识别/忽略）：

1) 建链账户（必填 operation_id；name 可选）
POST /v1beta1/account
{"operation_id":"artex252poc1794306584","name":"artex_poc_252"}
→ 200 {"data":{"account":"iaa10fmyvzuzkhh622sx9z9xt8t5zaer7985u5ntns",...}}
回读 GET /v1beta1/accounts?name=artex_poc_252 → status=1；GET /v1beta1/accounts?limit=1 → total_count 512→513

2) 建 NFT 类（必填 name / owner / operation_id；symbol 可选）
探测法（不写）：{"name":"x"} → 400 owner required；+owner → 400 operation_id required
POST /v1beta1/nft/classes
{"name":"artex-poc-252","owner":"<上一步 account>","symbol":"ARTPOC","description":"proof","operation_id":"artex252cls1794306584"}
→ 200 {"data":{"task_id":"...","operation_id":"..."}}
回读 GET /v1beta1/nft/classes?owner=<account> → id=avatawzdj3j2hmoitrb9q381wjwhfo1t, tx_hash=ff7dc2d5...

3) 铸造 NFT（必填 name / operation_id；recipient、uri、uri_hash 可选）
POST /v1beta1/nft/nfts/<class_id>
{"operation_id":"artex252nft1794306584","name":"artex-poc-252-nft","recipient":"<account>","uri":"https://example.invalid/x.json","uri_hash":"1"}
→ 200 {"data":{"task_id":"artex252nft1794306584",...}}
回读 GET /v1beta1/nft/classes/<class_id> → nft_count=1；GET /v1beta1/nft/nfts?class_id=<class_id> → id=avatamqabble8olmeqjin2efsarqqxrd, status=active, tx_hash=95d1b3a7...

要点：
- 铸造是异步任务，200 只给 task_id；务必要用 classes/{id} 的 nft_count 与 nfts?class_id= 回读确认，别以 200 即下结论。
- 必填字段探测时先不带 operation_id，避免“凑齐必填即写入”。
- 网关偶发 TLS UNEXPECTED_EOF（proxy/风控），重试 3-4 次、间隔 3-5s 即可。
- MT 路径同理：/v1beta1/mt/classes、/v1beta1/mt/mt-mints/{class}/{mt_id}、/v1beta1/mt/mt-transfers/{class}/{owner}/{mt_id}（transfer 必填 recipient）。
- 只对测试链或已授权目标执行；生产链写入会造成真实资产变动。执行前记录完整清单（operation_id、object id、tx_hash）。