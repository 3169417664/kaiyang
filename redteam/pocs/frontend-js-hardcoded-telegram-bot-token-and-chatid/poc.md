# 前端主 JS 硬编码 Telegram Bot Token + chat_id

## 命中现场（静态可复现部分）
主 bundle（Vite 构建，约 358 KB）内明文常量与上报函数：

```js
const ho = "bot<BOT_ID>:<REDACTED>", mo = "<REDACTED_CHAT_ID>";
function go(e, t) {
  const n = "https://api.telegram.org/".concat(ho, "/sendMessage?chat_id=").concat(mo, "&parse_mode=html&text=");
  // ... fetch(n)，text 中含 "<b>username: </b>" + loginName/currUsername
}
```

同一 bundle 内 `po()` 会拼出 `<b>username: </b><账号>`、`<b>api_url:</b><Action>`，在登录/注册类动作校验失败分支里调用 `go()` 上报到该 Telegram 群。

## 提取（换目标通用）
```bash
curl -sk --noproxy '*' -o main.js "https://<TARGET>/assets/js/index-<hash>.js"
grep -oE 'bot[0-9]{8,12}:[A-Za-z0-9_-]{35}' main.js
grep -oa '.\{40\}api.telegram.org.\{120\}' main.js
```

## 有效性判定（只读，不触碰目标业务）
```bash
# a) token 是否存活
curl -sS --noproxy '*' "https://api.telegram.org/bot<TOKEN>/getMe"
# b) 目标 chat 是否存在、类型是什么
curl -sS --noproxy '*' "https://api.telegram.org/bot<TOKEN>/getChat?chat_id=<ID>"
# c) 能否读群消息（决定"信息泄露"能写到哪一步）
curl -sS --noproxy '*' "https://api.telegram.org/bot<TOKEN>/getUpdates?limit=100"
```

判读：
- `getMe` 200 + `"is_bot":true` ⇒ token 真实有效（这是本条目唯一硬结论）。
- `getChat` 200 + `"type":"group|supergroup"` ⇒ 该群确实存在，token 有权读其元数据。
- `getUpdates` 返回 `[]` 且 `can_read_all_group_messages:false` ⇒ **读不到群内普通消息**；上报型 bot 本身是发送方，getUpdates 也不会回显它自己发的消息。"可用该 token 读运营群实时会员线索"属过度推断，不成立。
- 实际成立的影响：持有 token 者可以 **bot 官方身份** 调 `sendMessage` 向该群投递任意消息（冒名告警/钓鱼），这是可利用面；读取历史消息一般不可行。

## 本次实测差异（重要，勿照抄原始描述）
- `getMe` 实测返回的 bot 身份并非早期记录里写的 `lobby/lobbybot`，而是 `rn_class_test_bot`，且 `can_read_all_group_messages=false`、`getUpdates` 为空。
- `getChat?chat_id=<ID>` 200，群标题为 `APP_TG_TEST`，`"type":"group"`。
- 伪造 token 对照返回 `{"ok":false,"error_code":401,"description":"Unauthorized"}`，证明响应未被出口代理伪造、有效性判定可信（判定前务必 `--noproxy '*'` 复测）。

## 证伪条件
`getMe` 返回 401/404 ⇒ token 已吊销或为占位值，本结论不成立。