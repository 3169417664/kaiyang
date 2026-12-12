## 适用
token 已由 getMe 证实存活，但审查要求"实际利用"证据，而 sendMessage/setWebhook 又会留下可见痕迹或打断生产。

## 原理
Bot API 的管理类方法（setMyCommands / setMyName / setMyDescription / setChatMenuButton / setWebhook）
全部共享同一 token 权限。**把当前值原样写回 = 幂等写操作**：返回 ok:true 即证明 token 具备完整管理写权限，
同时目标状态零变化、用户零感知。

## 步骤
```bash
TOK='<bot_id>:<secret>'
curl -s "https://api.telegram.org/bot$TOK/getMyCommands" -o cmds_before.json
python3 -c "import json;d=json.load(open('cmds_before.json'));open('setcmds.json','w').write(json.dumps({'commands':d['result']}))"
sha256sum cmds_before.json

curl -s -X POST -H 'Content-Type: application/json' -d @setcmds.json \
  "https://api.telegram.org/bot$TOK/setMyCommands"
# 期望：{"ok":true,"result":true}

curl -s "https://api.telegram.org/bot$TOK/getMyCommands" -o cmds_after.json
sha256sum cmds_before.json cmds_after.json   # 两值相同 → 状态零变化

# 边界（安全，不会吞消息）：webhook 模式下 getUpdates 必 409
curl -s "https://api.telegram.org/bot$TOK/getUpdates?offset=-1&limit=1"
```

## 判据
- setMyCommands 返回 `{"ok":true,"result":true}` 且前后 sha256 一致 → **写权限已实测**，不是"理论上可接管"。
- getUpdates 返回 409 Conflict → 无法读取历史/排队消息（Bot API 无历史接口），数据读取面到此为止。
- 若还需判断 webhook 是否校验 secret，可对 webhook URL 直发伪造 update，但先 GET 一次确认函数可达：
  目标云函数若返回 Google 503 页面，则入站控制面不可用，此路暂时打不通，不要反复重试。

## 坑
- webhook 重新 set 时若原配置有 secret_token，不带 secret_token 会把它清掉 → 不要用 setWebhook 做写证明，用 setMyCommands。
- 命令集可能是 AI 代理（OpenClaw 等）的控制面，含 exec/approve/export_session/pair/phone；这类 token 的价值远高于普通客服 bot。
- token 原文不入报告，写 `<bot_id>:<REDACTED>`；本地文件 600 权限，用完删除。