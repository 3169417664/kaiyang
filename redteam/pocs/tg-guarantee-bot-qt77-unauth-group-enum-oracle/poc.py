probe.py（Telethon 单进程，逐条取原始回显，输出到 pN.log）

```python
from telethon.sync import TelegramClient
import time, sys

api_id = 2040
api_hash = 'b18441a1ff607e10a989891a5462e627'
BOT = 'qt77'

def snap(c, tag):
    m = c.get_messages(BOT, limit=1)
    txt = m[0].raw_text if m else ''
    open(f'{tag}.log', 'w', encoding='utf-8').write(txt)
    print(f'--- {tag} ---\n{txt}\n')

with TelegramClient('acct2c', api_id, api_hash) as c:
    c.send_message(BOT, '/start'); time.sleep(3)
    snap(c, 'p1')                                   # 功能键盘 = 无鉴权
    c.send_message(BOT, '验公群 %'); time.sleep(4)
    snap(c, 'p2')                                   # 共计找到 503 个群
    c.send_message(BOT, '验公群 6_5_'); time.sleep(3)
    snap(c, 'p3')                                   # 7 条，证明 _ 通配
    for gid in ('6057',):
        c.send_message(BOT, f'查 {gid}'); time.sleep(3)
        snap(c, f'p4_{gid}')                        # 群主/私有邀请/押金
    for u in ('@yima', '@notexist_zz9'):
        c.send_message(BOT, f'验证 {u}'); time.sleep(2)
        snap(c, f'p5_{u.strip("@")}')               # 白名单 yes/no
    c.send_message(BOT, '💰 钱包查询'); time.sleep(2)
    c.send_message(BOT, 'TFrApRxigkVTSLkV4ZZGReTQ48YaBNGT8B'); time.sleep(3)
    snap(c, 'p6')                                   # USDT/TRX 余额 + 被查询次数
```

原样回显（关键几条）：
```
p1: [七天主群][人工客服][官方验证][公群查询][拉专群][公群报备][押金地址][自助供需][七天曝光][七天公告][七天自营][钱包查询]
p2: 共计找到503个群
p3: 共计找到7个群
p4_6057: 🏪 公群信息
          群主： @yima
          名称：公群E组6057-...-10888U
          状态：✅ 运营中
          开群时间：2026-09-15 00:00:00
          公群地址：https://t.me/+GQtMhZyDhqo1MDQ0
          押金：10888U
p5_yima: ✅ 是平台方人员（七天担保工作人员）
p5_notexist_zz9: ❌ 不是平台方人员
p6: 识别地址：TFrAp...
    USDT余额：1344118.06
    TRX余额：495.65
    被查询次数: 368
    地址创建时间：2026-10-16 23:35:03
    最新交易时间：2026-11-12 19:27:27
```

要点：通配枚举优先用 '%' 拿总数，再用 '_'（单字符）或 6_5_ 这类前缀掩码分页；群邀请链接是 t.me/+ 私有链，直接 join 即进群；所有命令都是中文自然短语 + 空格 + 参数，不需要 slash。