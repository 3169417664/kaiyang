import json,base64
import numpy as np, cv2
from cryptography.hazmat.primitives.ciphers import Cipher,algorithms,modes

def crack(post_json):
 d = post_json("captchaGet", {"position":"register"})["data"]
 bg = cv2.imdecode(np.frombuffer(base64.b64decode(d["originalImageBase64"]),np.uint8), cv2.IMREAD_COLOR)
 jg = cv2.imdecode(np.frombuffer(base64.b64decode(d["jigsawImageBase64"]),np.uint8), cv2.IMREAD_UNCHANGED)
 a = jg[:,:,3]; ys,xs = np.where(a>10)
 tpl = jg[ys.min:ys.max+1, xs.min:xs.max+1, :3]; mask = a[ys.min:ys.max+1, xs.min:xs.max+1]
 x = cv2.minMaxLoc(cv2.matchTemplate(bg, tpl, cv2.TM_CCOEFF_NORMED, mask=mask))[3][0]
 key = d["secretKey"].encode; pt = json.dumps({"x":x,"y":5},separators=(',',':')).encode
 pt += bytes([16-len(pt)%16])*(16-len(pt)%16)
 e = Cipher(algorithms.AES(key), modes.ECB).encryptor
 pj = base64.b64encode(e.update(pt)+e.finalize).decode
 body = {"pointJson":pj,"token":d["token"],"captchaType":"6","position":"register"}
 return body, post_json("captchaCheck", body)
