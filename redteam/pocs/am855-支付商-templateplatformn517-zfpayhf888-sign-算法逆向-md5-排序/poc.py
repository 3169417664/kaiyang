算法：sign = md5( "&".join(f"{k}={v}" for k in sorted(keys)) + merchantKey )
- keys 按字母升序（amount,mchKey,mchOrderNo,nonce,notifyUrl,product,timestamp 之类），无尾随 '&'
- merchantKey 来自 addOnlinePayOrder 回体 data.onlinePayResultMap.payResult.paymentMerchantKey（本例 kys3hwpkdx77V9RaSIUogTb，商户号 mchKey=1010）
- 下单 postData 签名域含 notifyUrl（站点侧可控），查询域签名域仅 mchKey/mchOrderNo/nonce/timestamp
- 服务端在签名错误时会把「正确签名字符串 ... [您的秘钥]」明文回显 → 可直接据此校准

查单（自有订单）：
GET {queryUrl}?mchKey=1010&mchOrderNo=<order>&nonce=<随机8~32>&timestamp=<ms>&sign=<md5(排序串+key)>
→ {"code":"200","data":{"payStatus":"PROCESSING|SUCCESS|...","serialOrderNo":"P...","url":{...}}}
缺失参数 code:102 逐项点名；nonce 长度 8~32。

Python：
import hashlib,time,random,string,urllib.parse,urllib.request
def sign(fields, key):
    base="&".join(f"{k}={fields[k]}" for k in sorted(fields) if k!="sign" and fields[k] is not None)
    return hashlib.md5((base+key).encode()).hexdigest()
# query
f={"mchKey":"1010","mchOrderNo":"OPE...","nonce":"".join(random.choices(string.ascii_lowercase+string.digits,k=12)),"timestamp":str(int(time.time()*1000))}
f["sign"]=sign(f, key)
urllib.request.urlopen(qurl+"?"+urllib.parse.urlencode(f))

注：notifyUrl 回调端点外呼 HTTP 999（WAF），伪回调置单未推进；入账仍依赖支付商侧真实付款。