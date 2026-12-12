## 判据
- 页面为 5072 字节 Vue 外壳，真实 bundle 在 /js/app.<hash>.js；grep `-api/` 与 AES 密钥（`key\w{28,}` / 32 字节字符串）即可。
- 任意 POST 带 `Content-Type: application/json` + 体 `{}` 返回 `Request forbid` / `Rpc header data err` 说明需要 aes_data 封包与业务头。
- 关键业务头：`business_code: 30001001`（不加它 + aes_data 会返回 code 500 "Rpc header data err"；加 business_code 但明文 body 会被 Cloudflare 400 或网关 500 Request forbid）。

## 加密/解密
ct = AESGCM(key).encrypt(iv=12 随机字节, pt=json.dumps(obj,separators=(',',':')))
aes_data = urlsafe_b64encode(iv+ct).rstrip('=')
响应 data.aes_data 同格式，解密即明文 JSON。

## 未授权面（uuu8pg 实测）
- /game-api-mic/api/v1/gameOrder/getPlatformGameOrderList：全站实时投注流水（page/pageSize 被服务端强制 1/10）
- /game-api-mic/api/v1/gameCategory/getGameCategoryList：游戏分类（注意路径不是 gameOrder）
- /game-api-mic/api/v1/game/getGameList：游戏目录 994 个，含 supplier_code 与 online_member（实时在线人数），pageSize 固定 10、需按 page 翻 & 可按 category_code 过滤
- 对照：/agent-api 401、/admin-api 401/402 —— 说明用户侧网关与后台网关隔离不严，逐个前缀扫即可
- 无效方向：getUserGameOrderList/getEsUserGameOrderList 字段 user_account/user_id 不参与过滤（注入串与合法值均空），明细接口无法越权

## 脚本
python3 + cryptography AESGCM；requests 需带完整头集（UA、version/source/business/timezone/language/content_language/device_id、business_code），否则 Cloudflare 403。