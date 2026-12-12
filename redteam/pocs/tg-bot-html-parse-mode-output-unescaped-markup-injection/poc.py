# Telegram bot 回包 HTML 标记注入（parse_mode=HTML 且用户输入未转义）

> 目标族：私聊内以 ReplyKeyboard 菜单提供「发一行『姓名 18位身份证号码』→ 回包复述并报余额/格式」的查档类 bot。
> 本例：@hujizhaobot（tg user id 8488700160），入口菜单「假地址」→ 假地址PLC 查询模式。

## 0. 结论速览

| 步骤 | 操作 | 实测回包 | 判定 |
|---|---|---|---|
| 1 | sendMessage(bot, `假地址`) | `📥请向机器人发送\n\n当前查询：假地址PLC\n发送格式：姓名 18位身份证号码\n消耗积分：1积分` | 进入查档输入模式 |
| 2 | sendMessage(bot, `<b>BB</b> 110101199001011237`) | `BB 110101199001011237\n当前余额不足，请先充值！`（msg id 3867，entities 含 Bold 覆盖 BB） | 输入被原样拼进回包且回包按 HTML 解析 → 标记注入成立 |
| 3 | sendMessage(bot, `张三 110101199001011237`) | `张三 110101199001011237\n当前余额不足，请先充值！` | 对照：纯文本完整回显、无实体 → 差异来自 parse_mode，而非回声机制 |

影响边界：回包只回给发起者本人，未观察到转发到管理频道/其他用户。severity = low：可在自己会话里伪造「官方格式」提示、超链接与隐藏文本。

## 1. 前置

- 可登录的 Telegram 账号 + telethon（本环境沿用既有 acct2c 会话，MTProto 直连/经 TG 前置代理）。
- 单进程运行；新号 24h 内有风控，别频繁换 IP/重连（症状是 AUTH/RPC 错误，与业务判据无关）。
- 不需要积分/余额：走「该号码格式有误」或「当前余额不足」分支就会回显前缀。
- 必须先进入目标 bot 的查询模式（本例发「假地址」），否则输入会被当成菜单命令吞掉。

## 2. 复现脚本（telethon）

```python
#!/usr/bin/env python3
# pip install telethon
import asyncio, os
from telethon import TelegramClient

API_ID   = int(os.environ["TG_API_ID"])
API_HASH = os.environ["TG_API_HASH"]
SESSION  = os.environ.get("TG_SESSION", "acct")
BOT      = "@hujizhaobot"

PAYLOAD = "<b>BB</b> 110101199001011237"   # 18位号码为格式合法的示例值
CONTROL = "张三 110101199001011237"

async def main():
    async with TelegramClient(SESSION, API_ID, API_HASH) as c:
        b = await c.get_entity(BOT)

        # 1) 进入假地址PLC 查档模式
        await c.send_message(b, "假地址")
        await asyncio.sleep(3)
        async for m in c.iter_messages(b, limit=1):
            print("ENTRY :", repr(m.message))

        # 2) 载荷 + 对照
        for p in (PAYLOAD, CONTROL):
            await c.send_message(b, p)
            await asyncio.sleep(3)

        # 3) 取证：文本 + 实体（关键判据）
        async for m in c.iter_messages(b, limit=8):
            ents = [type(e).__name__ for e in (m.entities or [])]
            print("MSG   :", repr(m.message[:200]), ents)

if __name__ == "__main__":
    asyncio.run(main())
```

## 3. 判据

1. 载荷回包的 `msg.message` 里 **字面 `<b>`/`</b>` 消失**，只剩 `BB 110101199001011237`；
2. 同一条消息 `msg.entities` 出现 `MessageEntityBold`（offset=0, length=2，正好覆盖 BB）；
3. 对照（纯文本姓名）回包字面完整、entities 为空。

三条同时成立才判定「服务端以 parse_mode=HTML 发送且未转义用户输入」。第 2 条是核心：Telegram 客户端对纯文本消息不会吞标签，只看「尖括号没了」容易误判。

## 4. 失败时的常见原因

- **没进查询模式**：未先发「假地址」，输入被 ReplyKeyboard 当菜单键处理，无回显。
- **载荷缺号码**：只发 `<b>BB</b>` 会命中「号码格式有误」分支且不拼前缀，看不到注入点。
- **bot 未设置 parse_mode**：此时标签会字面出现在 `msg.message` 里，无注入，不要硬报。
- **在群里打**：本族只在私聊回包，群里无回显/无响应，不代表不存在。
- **换号/并发**：TG 风控报错，和业务判据无关。

## 5. 影响与未验证的升级面

- 已证：发起者本人会话内可注入任意 Telegram 支持的 HTML（粗体、`<a href>`、隐藏文本），可伪造「官方提示 / 查询结果格式」做社工。
- 未证：回包若在充值后的回单图、上游报单或客服转发中再次拼入运营侧可见消息，则可升级为对运营者的标记/链接注入；本轮未观察到任何转发路径，报告中不得当作已成立。