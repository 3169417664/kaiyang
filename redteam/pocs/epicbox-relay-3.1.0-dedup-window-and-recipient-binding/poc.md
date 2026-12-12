# Epicbox relay 3.1.0 消息去重与收件人绑定（在 fact#11551 基础上补充已证否结论）

## 结论
1) `POST /v1/post` 对**精确签名载荷**（str + signature，from/to 不参与）幂等去重，且至少 5 分钟内不过期：同一 (from:A,to:B,str:S,sig_A(S)) 在 +34.5s / +105.4s / +305.0s 重投都返回原 id；仅把 `to` 改成 A 或 C 再投也返回原 id，且 A/C 邮箱 pull 为空。
2) 真正的投递邮箱由**签名覆盖的 str 内的 destination.public_key** 决定，请求里的 `to` 字段不权威：同一 str 用新签名（to=C）虽得到新 id，但消息落在 destination.public_key=B 的邮箱，C 邮箱为空。
3) `from` 与签名公钥强绑定，且在去重判断前校验：from=B 配 sign_A(S) → HTTP 400 `{"error":"Error postslate signature."}`，不能借去重短路伪造 from。
4) `POST /v1/pull` 非破坏性：未 ack 消息长期留存并逐次累加 `attempt`；空邮箱单独 pull 可能 >45s 不返回（客户端超时），建议 pull 时附带一个确定有消息的自控 mailbox 作 sentinel 以即时返回。

## 安全含义
- 捕获到他人已签 slate（无对应私钥）时，改 `to` 重放**不会**重定向投递，也无法在同 str 上制造新消息；重定向面由「签名覆盖收件人 + 载荷去重」双重封住。
- 只有持有发件私钥者才能对同一 str 重新签名并产生新消息；不构成越权。
- 若后续要测「换收件人」必须同时改 str.destination.public_key 并重新签名（等于发件人自己改），否则测的仍是原收件人。

## 复现要点
- 地址：base58check(version 0x0100 + 33B compressed secp256k1 pubkey + sha256d 前 4 字节)。
- post 签名 = sign(str)；pull 挑战 = `ebh-<unix>-<hex>`，签名对象 `<challenge>@<identity>`（identity 如 epicbox.nonkyc.io:443），单次使用、1200s。
- 请求与响应原始样本见 /opt/artex/data/tasks/30/i11333/raw.log。