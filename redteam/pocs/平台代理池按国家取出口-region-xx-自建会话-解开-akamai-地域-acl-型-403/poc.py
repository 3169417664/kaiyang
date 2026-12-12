import json,subprocess,secrets,time
cfg=json.load(open('/opt/artex/data/proxy-pool/config.yaml'))
p=cfg['proxies'][0]
u="dzcc1253214-region-BR-sid-%s-t-30"%secrets.token_hex(4)
proxy="http://%s:%s@%s:%s"%(u,p['password'],p['server'],p['port'])
print(subprocess.run(["curl","-sk","-m","25","-x",proxy,
    "http://ip-api.com/json/?fields=country,countryCode,isp,query"],capture_output=True,text=True).stdout)
# 之后: curl -x "$proxy" -A "$UA" https://<target>/...