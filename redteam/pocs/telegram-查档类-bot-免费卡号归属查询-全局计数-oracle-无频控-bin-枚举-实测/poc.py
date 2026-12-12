import asyncio, json, re, time, os
from telethon import TelegramClient
API_ID=2040; API_HASH="b18441a1ff607e10a989891a5462e627"
SESS="acct2c.session"

async def main():
    c=TelegramClient(SESS,API_ID,API_HASH); await c.connect()
    ent=await c.get_entity("chadangbot")
    async def last_id():
        m=await c.get_messages(ent,limit=1); return m[0].id if m else 0
    async def send(text,timeout=25):
        mid=await last_id(); await c.send_message(ent,text)
        t0=time.time(); got=None
        while time.time()-t0<timeout:
            for m in await c.get_messages(ent,limit=10,min_id=mid):
                if not m.out and m.raw_text:
                    if "查询处理中" in m.raw_text: continue
                    got=m.raw_text; break
            if got: break
            await asyncio.sleep(1)
        print(text,"->",got,flush=True); return got
    await send("/start"); await send("💳归属查询（免费）")
    prefixes=["622200","622260","622700","621226","621558","621799","621661","621785","622262",
              "623058","621415","620521","622188","622150","621098","622821","622845","622846",
              "623091","622848","622202","621700"]
    out=[]
    for p in prefixes:
        card=p+"0"*(19-len(p)); r=await send(card); out.append({"card":card,"reply":r})
        await asyncio.sleep(2)
    json.dump(out,open("bin_enum.json","w"),ensure_ascii=False,indent=1)
    await c.disconnect()
asyncio.run(main())