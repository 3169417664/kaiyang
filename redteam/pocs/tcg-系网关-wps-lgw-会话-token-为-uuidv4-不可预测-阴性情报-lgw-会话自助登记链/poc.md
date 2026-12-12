## 阴性：token 不可预测
- 格式：36 字符 UUID，32 hex = 128 bit；version 位恒 '4'，variant 位恒 10x ⇒ UUIDv4 / 122 bit CSPRNG。
- 非 JWT：无 '.' 分段，无 header.payload.signature，故 HS256 弱密钥校验不适用。
- base64(url) 解码 = 16 字节随机数，可打印率 0.250，无可解 payload。
- 不含 customerId（十进制/大端 hex/小端 hex）、不含登录毫秒时间戳（十进制/BE/LE）、不含 UUIDv1 时间字段（9 档偏移全 0 命中）。
- 同主体跨登录：平均汉明距离 59.3（A）/62.0（D）bit /128，共享 ≥8 hex 前后缀 0/6；固定位仅 pos12='4'。
- 派生试算：390 种子（cid/user/merchant/ts_ms/ts_s/ts_min 单双三组合 × 8 分隔符 + 9 前缀）× md5/sha1/sha256/sha512 × {raw-32, tail-32, nameV3, nameV5} + base64 再哈希 = 14,040 次，0 命中。
- 归档 176 样本：v4 = 176/176，v1 = 0，单字符熵 3.985 bit，无单调段、无恒定差分。

## 正向：LGW 会话自助登记链（可复用）
1. `GET /lgw/sessions/{刚登录的 WPS token}` → 401/81B `CUSTOMER_NOT_LOGIN`（未登记）
2. `POST /lgw/sessions` body `{"customerId":<id>,"token":"<WPS token>","merchant":"<merchant>","customerName":"<user>","gameGroupSeries":[]}` → 200/0B（customerId/customerName 不参与凭据判定）
3. `GET /lgw/sessions/{同一 token}` → 200/308B，token 字段与输入逐字符相同（不换发），返回 customerId + customerName + merchant + state + platformFeeRates
⇒ 拿到任意合法 WPS token 即可零口令/零 OTP 换出主体身份；配合匿名 `DELETE /lgw/sessions/{token}` 可注销。

## 判据与红线口径
- oracle：GET /lgw/sessions/{cand} 的 200（308B）vs 401（81B, sha 5ada583837cdbe69）有明确真假分叉，可作判真器。
- 只在自有主体上做构造自证；不枚举他人 token 空间。