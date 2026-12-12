## 判据
token 形态：`<纯数字 bot_id>:<35 位 [A-Za-z0-9_-]>`，多见于前端 JS / APK 解包 / 日志 / .env 泄露。
前端调用特征：`api.telegram.org/bot${T}/sendMessage`，常量旁常带 chat_id 与占位符 `YOUR_TELEGRAM_BOT_TOKEN_HERE`（未清理即真实值）。

## 静态定位（先做这一步，零风险）
```bash
BASE='https://<target>'
curl -sS "$BASE/" | grep -oE '/assets/index-[A-Za-z0-9_-]+\.js'        # 找主 bundle（Vite/SPA）
curl -sS "$BASE/assets/index-XXXXXXXX.js" -o bundle.js && wc -c bundle.js

# 同一 token 出现几次（本目标：5 处）
grep -oE '[0-9]{8,12}:[A-Za-z0-9_-]{35}' bundle.js | sort | uniq -c
# 占位符残留 = 发布时未替换配置（强证据）
grep -oE 'YOUR_TELEGRAM_BOT_TOKEN_HERE' bundle.js
# 顺带拿通知接收方 chat_id 常量
grep -oE 'const [A-Za-z_]+="[0-9]{8,12}:[A-Za-z0-9_-]{35}",[A-Za-z_]+="[0-9]+"' bundle.js
# 调用点上下文
grep -oE '.{80}api\.telegram\.org/bot.{120}' bundle.js
```
判据：同一 token 在注册 / 登录 / 工单 / 用户信息推送等多条业务逻辑里重复出现，且保留占位符判空分支 → 真实凭据落盘到客户端，而非示例值。

## 只读验证四步（按序，全部无副作用）
```bash
TG='<bot_id>:<secret>'
curl -s "https://api.telegram.org/bot$TG/getMe"                       # 身份：username/is_bot/can_read_all_group_messages
curl -s "https://api.telegram.org/bot$TG/getWebhookInfo"              # 资源：webhook URL（常见 Cloud Function）、pending、allowed_updates
curl -s "https://api.telegram.org/bot$TG/getChat?chat_id=<chat_id>"    # 影响：接收方是 private 用户还是群，拿到 first_name/username
curl -s "https://api.telegram.org/bot$TG/getMyCommands"               # 旁证：命令集可暴露 bot 背后的控制面（如 OpenClaw/Discord 桥接）
```
可选只读：`getMyName` / `getMyDescription` / `getChatAdministrators`(群) / `getChatMember`。

## 影响判定
- `sendMessage` 可冒充官方账号向有过会话的用户/运营者发消息 → 交易/金融类目标可做 OTP、入金、客服钓鱼。
- `setWebhook` 可把全量入站更新改道验证者服务器 → 劫持通知 + 原 webhook 业务中断。
- `getChat` 返回 `type=private` → 注册/登录/工单通知的唯一接收方就是运营者私聊，泄露同时暴露运营者身份，并说明通知内容（用户 email、城市等）以明文单聊外发。
- **边界**：Bot API 无法回溯读取历史消息，`getUpdates` 仅对已排队更新有效，且在 webhook 模式下会 409 Conflict / 抢占生产更新。
- 若 bot 命令集含 exec/approve/subagents 等代理控制指令，说明 token 关联 AI 代理控制面，风险升级（见下节实测）。

## 影响升级：命令集是 AI 代理控制面（OpenClaw 实测样本）
同一类目标上的第三次复验（只读）给出明确判据：
- `getChat?chat_id=<chat_id>` → `type=private`，first_name/username 为运营者本人 → 告警唯一接收方是个人私聊（登录含邮箱/IP/城市/设备、注册、KYC 含证件号、充值、工单、删号），不是群、不是审批群。
- `getMyCommands` → 39 条，典型条目：
  - `approve` — "Approve or deny exec requests."（审批远端命令执行）
  - `exec` / `subagents` / `elevated`
  - `restart` — "Restart OpenClaw."
  - `phone` — "Arm/disarm high-risk phone node commands (camera/screen/writes)."
  - `pair` / `dock_telegram`
- 含义：该 bot 不是充值/提现审批机器人，而是运营者 AI 代理（OpenClaw 一类）的 Telegram dock。持有 token 者：
  1) `setWebhook` 把入站 update 改道 → 收走运营者发给代理的全部指令，同时原 dock 静默失联（指令劫持 + 业务中断）；
  2) `sendMessage` 冒充官方客服，向"平时只接收真实告警"的私聊投递消息，社工可信度极高；
  3) `getMyCommands`+`setMyCommands` 可确认/篡改代理命令面。
- 定级：不要当普通通知 bot 处理，至少 high。报告里写"能力"（可接管 dock），不写"已劫持"。

## 复验/回归要点（token 类凭据必须证"现在还活着"）
审查报告里"硬编码 token"很容易被质疑是历史遗留或示例值，用两步闭环：
1. `getMe` 返回 `ok:true` 且 username/id 与业务自称对得上 → 凭据有效；
2. `getWebhookInfo.url` 落在**目标自有域名/云函数**上 → 该 token 仍被生产调用，不是废弃测试值。
再加"同一 bundle 内多次出现 + 占位符判空残留"的静态证据，静态与动态互证即成立。
注意：`getMe` 只证明 token 有效，不证明验证者已利用；报告里"可接管"要写成能力而非既成事实。

## 失败时的常见原因
- `{"ok":false,"error_code":401,"description":"Unauthorized"}`：token 已被 revoke，或复制时截断（冒号后必须 35 位）。
- `getChat` 返回 `chat not found`：该 chat_id 不是此 bot 的会话对象，不代表 token 无效；用 getWebhookInfo/getMe 复核。
- `getWebhookInfo` 的 url 为空且 `pending_update_count>0`：bot 处于 long-polling，别用 getUpdates 取更新（会吞掉生产消息）。
- `getMyCommands` 返回空数组：只说明命令未设置，不代表 bot 无用；影响面改用 getWebhookInfo + getChat 判定。
- 只看到 `YOUR_TELEGRAM_BOT_TOKEN_HERE`：占位符未替换，无凭据泄露，停止。
- bundle 404 / 被 CSP 挡住：换 hash 版本、从 CDN 历史版本或 sourcemap 里取同一常量。

## OPSEC / 纪律
- 不要为"证明"去 sendMessage（运营者可见）或 setWebhook（打断生产、丢更新）。只读四步足以构成"身份→权限→资源→影响→控制面性质"闭环。
- 必要时才临时 setWebhook 并在同一秒恢复原 URL，且需任务授权；默认禁止。
- token 属于高价值凭据：落凭据库，报告/正文一律写 `<bot_id>:<REDACTED>`，不写原值；本地保存用 600 权限文件并加密，用完 shred。
- 请求侧建议固定 UA、HTTP/1.1（`curl --http1.1`），并把原始响应落盘到任务产物目录，便于第三方复核。

## 处置建议
- BotFather revoke 旧 token；通知逻辑移到服务端（Secret Manager / 环境变量），前端不直连 api.telegram.org。
- 全量清理历史 bundle、CDN 缓存、sourcemap 中的同一 token 与其它密钥。
- webhook 配置 `secret_token`，Cloud Function 侧校验 `X-Telegram-Bot-Api-Secret-Token`；`allowed_updates` 收敛到业务必需类型。
- 泄露窗口内是否存在冒充客服的 sendMessage 行为需用户侧告警确认（Bot API 无审计日志）。